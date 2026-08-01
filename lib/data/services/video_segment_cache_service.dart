import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../shared/file_source/file_source.dart';

/// SMB 视频的持久分段缓存。
///
/// 缓存以 1 MiB 为单位保存，跨播放会话复用，并按段级 LRU 控制总容量。
class VideoSegmentCacheService {
  factory VideoSegmentCacheService({
    String? cacheDirectory,
    int capacityBytes = defaultCapacity,
  }) => VideoSegmentCacheService._(cacheDirectory, capacityBytes);

  VideoSegmentCacheService._(this._cacheDirectoryOverride, this._capacityBytes);

  static const int segmentSize = 1024 * 1024;
  static const int prefetchSegmentCount = 64;
  static const int defaultCapacity = 500 * 1024 * 1024;
  static const int minCapacity = 128 * 1024 * 1024;

  static const String _indexFileName = 'video_index.json';

  final String? _cacheDirectoryOverride;
  int _capacityBytes;

  Directory? _cacheDirectory;
  Future<void>? _initialization;
  final Map<String, int> _accessIndex = {};
  final Map<String, Future<File>> _inFlight = {};
  final Set<String> _pinnedSegments = {};

  int _sizeBytes = 0;
  Future<void> _operationQueue = Future.value();
  Timer? _indexSaveTimer;
  bool _indexDirty = false;

  int getCapacity() => _capacityBytes;

  Future<VideoSegmentCacheSession> openSession({
    required FileSource fileSource,
    required String relativePath,
    required int fileSize,
    DateTime? modifiedAt,
  }) async {
    await _ensureInitialized();
    final reader = await fileSource.openRangeReadSession(relativePath);
    final resolvedSize = reader.fileSize > 0 ? reader.fileSize : fileSize;
    if (resolvedSize <= 0) {
      await reader.close();
      throw ArgumentError.value(resolvedSize, 'fileSize', 'must be positive');
    }
    final normalizedPath = relativePath.replaceAll('\\', '/');
    final identity = [
      fileSource.sourceId,
      normalizedPath,
      resolvedSize,
      modifiedAt?.toUtc().microsecondsSinceEpoch ?? 0,
    ].join('\n');
    final cacheKey = sha256.convert(utf8.encode(identity)).toString();
    return VideoSegmentCacheSession._(
      service: this,
      reader: reader,
      cacheKey: cacheKey,
      fileSize: resolvedSize,
    );
  }

  Future<void> setCapacityBytes(int bytes) async {
    if (bytes < minCapacity) {
      throw ArgumentError('视频缓存容量不能小于 ${minCapacity ~/ (1024 * 1024)}MB');
    }
    _capacityBytes = bytes;
    await _ensureInitialized();
    await _runExclusive(_evictLocked);
  }

  Future<int> getSize() async {
    await _ensureInitialized();
    return _sizeBytes;
  }

  Future<String> getCacheDirectory() async {
    await _ensureInitialized();
    return _cacheDirectory!.path;
  }

  Future<void> clearCache() async {
    await _ensureInitialized();
    await _runExclusive(() async {
      _indexSaveTimer?.cancel();
      _indexSaveTimer = null;
      final directory = _cacheDirectory!;
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
      await directory.create(recursive: true);
      _accessIndex.clear();
      _sizeBytes = 0;
      _indexDirty = false;
    });
  }

  Future<void> dispose() async {
    _indexSaveTimer?.cancel();
    _indexSaveTimer = null;
    await _flushIndex();
  }

  Future<Uint8List> _readSlice(
    VideoSegmentCacheSession session, {
    required int offset,
    required int length,
  }) async {
    final segmentIndex = offset ~/ segmentSize;
    final segmentOffset = offset % segmentSize;
    final file = await _ensureSegment(session, segmentIndex, demand: true);
    final relativeKey = _relativeSegmentKey(session.cacheKey, segmentIndex);
    _pinnedSegments.add(relativeKey);
    try {
      final handle = await file.open(mode: FileMode.read);
      try {
        await handle.setPosition(segmentOffset);
        final bytes = await handle.read(length);
        await _touch(relativeKey);
        return bytes;
      } finally {
        await handle.close();
      }
    } finally {
      _pinnedSegments.remove(relativeKey);
    }
  }

  void _prefetch(VideoSegmentCacheSession session, int segmentIndex) {
    unawaited(
      _ensureSegment(
        session,
        segmentIndex,
        demand: false,
      ).then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  Future<File> _ensureSegment(
    VideoSegmentCacheSession session,
    int segmentIndex, {
    required bool demand,
  }) async {
    if (demand) session._beginDemand(segmentIndex);
    try {
      return await _ensureSegmentPrepared(
        session,
        segmentIndex,
        demand: demand,
      );
    } finally {
      if (demand) session._endDemand();
    }
  }

  Future<File> _ensureSegmentPrepared(
    VideoSegmentCacheSession session,
    int segmentIndex, {
    required bool demand,
  }) async {
    if (segmentIndex < 0 || segmentIndex * segmentSize >= session.fileSize) {
      throw RangeError.index(segmentIndex, const [], 'segmentIndex');
    }
    await _ensureInitialized();
    final relativeKey = _relativeSegmentKey(session.cacheKey, segmentIndex);
    final file = File(p.join(_cacheDirectory!.path, relativeKey));
    final expectedLength = _expectedSegmentLength(
      session.fileSize,
      segmentIndex,
    );

    if (await file.exists()) {
      final actualLength = await file.length();
      if (actualLength == expectedLength) {
        session.cacheHits++;
        await _touch(relativeKey);
        if (demand) session._noteDemand(segmentIndex);
        return file;
      }
      await _deleteSegment(relativeKey, file);
    }

    final existing = _inFlight[relativeKey];
    if (existing != null) {
      if (demand) session._promote(segmentIndex);
      final result = await existing;
      if (demand) session._noteDemand(segmentIndex);
      return result;
    }

    final future = _downloadSegment(
      session,
      segmentIndex,
      relativeKey,
      file,
      expectedLength,
      demand: demand,
    );
    _inFlight[relativeKey] = future;
    try {
      final result = await future;
      if (demand) session._noteDemand(segmentIndex);
      return result;
    } finally {
      if (identical(_inFlight[relativeKey], future)) {
        _inFlight.remove(relativeKey);
      }
    }
  }

  Future<File> _downloadSegment(
    VideoSegmentCacheSession session,
    int segmentIndex,
    String relativeKey,
    File file,
    int expectedLength, {
    required bool demand,
  }) async {
    final stopwatch = Stopwatch()..start();
    final bytes = await session._readSegment(segmentIndex, demand: demand);
    stopwatch.stop();
    if (bytes.length != expectedLength) {
      throw StateError(
        '视频分段短读: segment=$segmentIndex '
        'expected=$expectedLength actual=${bytes.length}',
      );
    }

    await file.parent.create(recursive: true);
    final partFile = File('${file.path}.part');
    if (await partFile.exists()) await partFile.delete();
    await partFile.writeAsBytes(bytes, flush: true);
    if (await file.exists()) await file.delete();
    await partFile.rename(file.path);

    session._recordDownload(bytes.length, stopwatch.elapsed);
    await _runExclusive(() async {
      _sizeBytes += bytes.length;
      _accessIndex[relativeKey] = DateTime.now().millisecondsSinceEpoch;
      _markIndexDirty();
      await _evictLocked();
    });
    return file;
  }

  Future<void> _touch(String relativeKey) async {
    _accessIndex[relativeKey] = DateTime.now().millisecondsSinceEpoch;
    _markIndexDirty();
  }

  Future<void> _deleteSegment(String relativeKey, File file) async {
    await _runExclusive(() async {
      if (await file.exists()) {
        final size = await file.length();
        await file.delete();
        _sizeBytes = _sizeBytes > size ? _sizeBytes - size : 0;
      }
      _accessIndex.remove(relativeKey);
      _markIndexDirty();
    });
  }

  Future<void> _evictLocked() async {
    if (_sizeBytes <= _capacityBytes) return;
    final entries = _accessIndex.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    for (final entry in entries) {
      if (_sizeBytes <= _capacityBytes) break;
      if (_pinnedSegments.contains(entry.key) ||
          _inFlight.containsKey(entry.key)) {
        continue;
      }
      final file = File(p.join(_cacheDirectory!.path, entry.key));
      if (await file.exists()) {
        final size = await file.length();
        await file.delete();
        _sizeBytes = _sizeBytes > size ? _sizeBytes - size : 0;
      }
      _accessIndex.remove(entry.key);
      _markIndexDirty();
    }
  }

  int _expectedSegmentLength(int fileSize, int segmentIndex) {
    final start = segmentIndex * segmentSize;
    final remaining = fileSize - start;
    return remaining < segmentSize ? remaining : segmentSize;
  }

  String _relativeSegmentKey(String cacheKey, int segmentIndex) =>
      p.join(cacheKey, '$segmentIndex.seg');

  Future<void> _ensureInitialized() => _initialization ??= _initializeCache();

  Future<void> _initializeCache() async {
    final override = _cacheDirectoryOverride;
    final directory = override == null
        ? Directory(
            p.join(
              (await getApplicationCacheDirectory()).path,
              'video_segments',
            ),
          )
        : Directory(p.join(override, 'video_segments'));
    await directory.create(recursive: true);
    _cacheDirectory = directory;

    await for (final entity in directory.list(recursive: true)) {
      if (entity is! File) continue;
      if (entity.path.endsWith('.part')) {
        await entity.delete();
        continue;
      }
      if (!entity.path.endsWith('.seg')) continue;
      final relativeKey = p.relative(entity.path, from: directory.path);
      final stat = await entity.stat();
      _sizeBytes += stat.size;
      _accessIndex.putIfAbsent(
        relativeKey,
        () => stat.modified.millisecondsSinceEpoch,
      );
    }

    final indexFile = File(p.join(directory.path, _indexFileName));
    if (await indexFile.exists()) {
      try {
        final decoded =
            jsonDecode(await indexFile.readAsString()) as Map<String, dynamic>;
        final access = decoded['access'] as Map<String, dynamic>? ?? const {};
        for (final entry in access.entries) {
          if (_accessIndex.containsKey(entry.key) && entry.value is num) {
            _accessIndex[entry.key] = (entry.value as num).toInt();
          }
        }
      } catch (_) {
        await indexFile.delete();
      }
    }
    _markIndexDirty();
    await _runExclusive(_evictLocked);
  }

  void _markIndexDirty() {
    _indexDirty = true;
    _indexSaveTimer ??= Timer(const Duration(seconds: 1), () {
      _indexSaveTimer = null;
      unawaited(_flushIndex());
    });
  }

  Future<void> _flushIndex() async {
    final directory = _cacheDirectory;
    if (!_indexDirty || directory == null) return;
    await _runExclusive(() async {
      if (!_indexDirty) return;
      final indexFile = File(p.join(directory.path, _indexFileName));
      final partFile = File('${indexFile.path}.part');
      await partFile.writeAsString(
        jsonEncode({'version': 1, 'access': _accessIndex}),
        flush: true,
      );
      if (await indexFile.exists()) await indexFile.delete();
      await partFile.rename(indexFile.path);
      _indexDirty = false;
    });
  }

  Future<T> _runExclusive<T>(Future<T> Function() operation) {
    final completer = Completer<T>();
    _operationQueue = _operationQueue.then((_) async {
      try {
        completer.complete(await operation());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }
}

class VideoSegmentCacheSession {
  VideoSegmentCacheSession._({
    required VideoSegmentCacheService service,
    required RangeReadSession reader,
    required this.cacheKey,
    required this.fileSize,
    // ignore: prefer_initializing_formals
  }) : _service = service,
       // ignore: prefer_initializing_formals
       _reader = reader;

  final VideoSegmentCacheService _service;
  final RangeReadSession _reader;
  final String cacheKey;
  final int fileSize;

  final Queue<_SegmentReadTask> _demandQueue = Queue();
  final Queue<_SegmentReadTask> _prefetchQueue = Queue();
  final Map<int, _SegmentReadTask> _queuedTasks = {};

  Future<void>? _pumpFuture;
  int _prefetchGeneration = 0;
  int? _lastDemandSegment;
  int _prefetchEnd = -1;
  int _demandPreparations = 0;
  bool _closed = false;

  int cacheHits = 0;
  int downloadedBytes = 0;
  Duration smbReadTime = Duration.zero;

  double get averageDownloadBytesPerSecond {
    final micros = smbReadTime.inMicroseconds;
    if (micros <= 0) return 0;
    return downloadedBytes * Duration.microsecondsPerSecond / micros;
  }

  Stream<Uint8List> streamRange({
    required int offset,
    required int length,
  }) async* {
    if (_closed) throw StateError('VideoSegmentCacheSession is closed');
    if (offset < 0 || length < 0) {
      throw ArgumentError('offset and length must be non-negative');
    }
    final end = (offset + length).clamp(0, fileSize);
    var position = offset.clamp(0, fileSize);
    while (position < end && !_closed) {
      final segmentOffset = position % VideoSegmentCacheService.segmentSize;
      final availableInSegment =
          VideoSegmentCacheService.segmentSize - segmentOffset;
      final remaining = end - position;
      final toRead = remaining < availableInSegment
          ? remaining
          : availableInSegment;
      final bytes = await _service._readSlice(
        this,
        offset: position,
        length: toRead,
      );
      if (bytes.isEmpty) break;
      yield bytes;
      position += bytes.length;
    }
  }

  Future<Uint8List> _readSegment(int segmentIndex, {required bool demand}) {
    if (_closed) {
      return Future.error(StateError('VideoSegmentCacheSession is closed'));
    }
    final existing = _queuedTasks[segmentIndex];
    if (existing != null) {
      if (demand) _promote(segmentIndex);
      return existing.completer.future;
    }

    final task = _SegmentReadTask(
      segmentIndex: segmentIndex,
      demand: demand,
      generation: _prefetchGeneration,
    );
    _queuedTasks[segmentIndex] = task;
    (demand ? _demandQueue : _prefetchQueue).add(task);
    _startPump();
    return task.completer.future;
  }

  void _promote(int segmentIndex) {
    final task = _queuedTasks[segmentIndex];
    if (task == null || task.demand) return;
    if (_prefetchQueue.remove(task)) {
      task.demand = true;
      _demandQueue.addFirst(task);
    }
  }

  void _beginDemand(int segmentIndex) {
    _demandPreparations++;
    final previous = _lastDemandSegment;
    final isSeek = previous != null && (segmentIndex - previous).abs() > 8;
    if (isSeek) {
      _cancelQueuedPrefetch();
      _prefetchEnd = segmentIndex;
    }
    _lastDemandSegment = segmentIndex;
  }

  void _endDemand() {
    _demandPreparations--;
    if (_demandPreparations < 0) _demandPreparations = 0;
    if (_demandPreparations == 0 &&
        (_demandQueue.isNotEmpty || _prefetchQueue.isNotEmpty)) {
      _startPump();
    }
  }

  void _noteDemand(int segmentIndex) {
    final lastSegment = (fileSize - 1) ~/ VideoSegmentCacheService.segmentSize;
    final desiredEnd =
        (segmentIndex + VideoSegmentCacheService.prefetchSegmentCount).clamp(
          0,
          lastSegment,
        );
    final start = _prefetchEnd < segmentIndex
        ? segmentIndex + 1
        : _prefetchEnd + 1;
    for (var index = start; index <= desiredEnd; index++) {
      _service._prefetch(this, index);
    }
    if (desiredEnd > _prefetchEnd) _prefetchEnd = desiredEnd;
  }

  void _cancelQueuedPrefetch() {
    _prefetchGeneration++;
    while (_prefetchQueue.isNotEmpty) {
      final task = _prefetchQueue.removeFirst();
      _queuedTasks.remove(task.segmentIndex);
      if (!task.completer.isCompleted) {
        task.completer.completeError(StateError('视频预读已被新的 seek 取代'));
      }
    }
  }

  void _startPump() {
    _pumpFuture ??= _pump().whenComplete(() {
      _pumpFuture = null;
      if (!_closed &&
          (_demandQueue.isNotEmpty ||
              (_prefetchQueue.isNotEmpty && _demandPreparations == 0))) {
        _startPump();
      }
    });
  }

  Future<void> _pump() async {
    while (!_closed && (_demandQueue.isNotEmpty || _prefetchQueue.isNotEmpty)) {
      if (_demandQueue.isEmpty && _demandPreparations > 0) return;
      final task = _demandQueue.isNotEmpty
          ? _demandQueue.removeFirst()
          : _prefetchQueue.removeFirst();
      if (!task.demand && task.generation != _prefetchGeneration) {
        _queuedTasks.remove(task.segmentIndex);
        if (!task.completer.isCompleted) {
          task.completer.completeError(StateError('视频预读已取消'));
        }
        continue;
      }
      try {
        final offset = task.segmentIndex * VideoSegmentCacheService.segmentSize;
        final remaining = fileSize - offset;
        final length = remaining < VideoSegmentCacheService.segmentSize
            ? remaining
            : VideoSegmentCacheService.segmentSize;
        final bytes = await _reader.read(offset: offset, length: length);
        if (!task.completer.isCompleted) task.completer.complete(bytes);
      } catch (error, stackTrace) {
        if (!task.completer.isCompleted) {
          task.completer.completeError(error, stackTrace);
        }
      } finally {
        _queuedTasks.remove(task.segmentIndex);
      }
    }
  }

  void _recordDownload(int bytes, Duration elapsed) {
    downloadedBytes += bytes;
    smbReadTime += elapsed;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _cancelQueuedPrefetch();
    while (_demandQueue.isNotEmpty) {
      final task = _demandQueue.removeFirst();
      _queuedTasks.remove(task.segmentIndex);
      if (!task.completer.isCompleted) {
        task.completer.completeError(StateError('视频读取会话已关闭'));
      }
    }
    await _pumpFuture;
    await _reader.close();
  }
}

class _SegmentReadTask {
  _SegmentReadTask({
    required this.segmentIndex,
    required this.demand,
    required this.generation,
  });

  final int segmentIndex;
  bool demand;
  final int generation;
  final Completer<Uint8List> completer = Completer<Uint8List>();
}
