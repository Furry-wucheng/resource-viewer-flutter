import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:resource_viewer/data/services/video_segment_cache_service.dart';
import 'package:resource_viewer/domain/models/file_entry.dart';
import 'package:resource_viewer/shared/file_source/file_source.dart';

void main() {
  group('VideoSegmentCacheService', () {
    late Directory cacheDirectory;
    late VideoSegmentCacheService service;

    setUp(() async {
      cacheDirectory = await Directory.systemTemp.createTemp(
        'video_segment_cache_test_',
      );
      service = VideoSegmentCacheService(
        cacheDirectory: cacheDirectory.path,
        capacityBytes: 2 * VideoSegmentCacheService.segmentSize,
      );
    });

    tearDown(() async {
      await service.dispose();
      if (await cacheDirectory.exists()) {
        await cacheDirectory.delete(recursive: true);
      }
    });

    test('coalesces concurrent reads for the same segment', () async {
      final source = _MemoryFileSource(
        sourceId: 'source',
        files: {
          'movie.mp4': Uint8List.fromList(
            List<int>.generate(1024, (index) => index % 251),
          ),
        },
        readDelay: const Duration(milliseconds: 20),
      );
      final session = await service.openSession(
        fileSource: source,
        relativePath: 'movie.mp4',
        fileSize: 1024,
        modifiedAt: source.modifiedAt,
      );

      final results = await Future.wait([
        session.streamRange(offset: 10, length: 100).expand((e) => e).toList(),
        session.streamRange(offset: 20, length: 100).expand((e) => e).toList(),
      ]);

      expect(results[0], source.files['movie.mp4']!.sublist(10, 110));
      expect(results[1], source.files['movie.mp4']!.sublist(20, 120));
      expect(source.readCount, 1);
      await session.close();
      expect(source.closeCount, 1);
    });

    test('cache identity isolates files with the same byte offset', () async {
      final source = _MemoryFileSource(
        sourceId: 'source',
        files: {
          'a.mp4': Uint8List.fromList(List<int>.filled(100, 1)),
          'b.mp4': Uint8List.fromList(List<int>.filled(100, 2)),
        },
      );
      final first = await service.openSession(
        fileSource: source,
        relativePath: 'a.mp4',
        fileSize: 100,
        modifiedAt: source.modifiedAt,
      );
      final second = await service.openSession(
        fileSource: source,
        relativePath: 'b.mp4',
        fileSize: 100,
        modifiedAt: source.modifiedAt,
      );

      expect(
        await first
            .streamRange(offset: 0, length: 10)
            .expand((e) => e)
            .toList(),
        List<int>.filled(10, 1),
      );
      expect(
        await second
            .streamRange(offset: 0, length: 10)
            .expand((e) => e)
            .toList(),
        List<int>.filled(10, 2),
      );
      expect(source.readCount, 2);
      await first.close();
      await second.close();
    });

    test('persists completed segments across service instances', () async {
      final bytes = Uint8List.fromList(
        List<int>.generate(512, (index) => index % 253),
      );
      final firstSource = _MemoryFileSource(
        sourceId: 'source',
        files: {'movie.mp4': bytes},
      );
      final firstSession = await service.openSession(
        fileSource: firstSource,
        relativePath: 'movie.mp4',
        fileSize: bytes.length,
        modifiedAt: firstSource.modifiedAt,
      );
      await firstSession
          .streamRange(offset: 0, length: bytes.length)
          .expand((e) => e)
          .toList();
      await firstSession.close();
      await service.dispose();

      service = VideoSegmentCacheService(
        cacheDirectory: cacheDirectory.path,
        capacityBytes: 2 * VideoSegmentCacheService.segmentSize,
      );
      final secondSource = _MemoryFileSource(
        sourceId: 'source',
        files: {'movie.mp4': bytes},
      );
      final secondSession = await service.openSession(
        fileSource: secondSource,
        relativePath: 'movie.mp4',
        fileSize: bytes.length,
        modifiedAt: secondSource.modifiedAt,
      );
      expect(
        await secondSession
            .streamRange(offset: 0, length: bytes.length)
            .expand((e) => e)
            .toList(),
        bytes,
      );
      expect(secondSource.readCount, 0);
      await secondSession.close();
    });

    test('an uncached seek takes priority over queued prefetch', () async {
      final source = _PatternFileSource(
        sourceId: 'source',
        fileSize: 80 * VideoSegmentCacheService.segmentSize,
        readDelay: const Duration(milliseconds: 10),
      );
      final session = await service.openSession(
        fileSource: source,
        relativePath: 'movie.mp4',
        fileSize: source.fileSize,
        modifiedAt: source.modifiedAt,
      );

      await session.streamRange(offset: 0, length: 1).expand((e) => e).toList();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      final seekOffset = 70 * VideoSegmentCacheService.segmentSize;
      await session
          .streamRange(offset: seekOffset, length: 1)
          .expand((e) => e)
          .toList();

      final seekReadIndex = source.readOffsets.indexOf(seekOffset);
      expect(seekReadIndex, inInclusiveRange(1, 2));
      await session.close();
    });

    test('evicts old segments and removes stale part files', () async {
      final stalePart = File(
        '${cacheDirectory.path}${Platform.pathSeparator}'
        'video_segments${Platform.pathSeparator}stale.part',
      );
      await stalePart.parent.create(recursive: true);
      await stalePart.writeAsBytes([1, 2, 3]);

      final size = 3 * VideoSegmentCacheService.segmentSize;
      final source = _MemoryFileSource(
        sourceId: 'source',
        files: {'movie.mp4': Uint8List(size)},
      );
      final session = await service.openSession(
        fileSource: source,
        relativePath: 'movie.mp4',
        fileSize: size,
        modifiedAt: source.modifiedAt,
      );
      await session
          .streamRange(offset: 0, length: size)
          .expand((e) => e)
          .toList();
      await session.close();

      expect(await stalePart.exists(), isFalse);
      expect(
        await service.getSize(),
        lessThanOrEqualTo(2 * VideoSegmentCacheService.segmentSize),
      );
    });
  });
}

class _MemoryFileSource extends FileSource {
  _MemoryFileSource({
    required this.sourceId,
    required this.files,
    this.readDelay = Duration.zero,
  });

  @override
  final String sourceId;
  final Map<String, Uint8List> files;
  final Duration readDelay;
  final DateTime modifiedAt = DateTime.utc(2026, 1, 1);

  int readCount = 0;
  int closeCount = 0;

  @override
  Future<RangeReadSession> openRangeReadSession(String relativePath) async {
    final bytes = files[relativePath]!;
    return _MemoryRangeReadSession(
      bytes: bytes,
      delay: readDelay,
      onRead: () => readCount++,
      onClose: () => closeCount++,
    );
  }

  @override
  Future<List<FileEntry>> listDirectory(String relativePath) async => const [];

  @override
  Future<FileEntry?> stat(String relativePath) async {
    final bytes = files[relativePath];
    if (bytes == null) return null;
    return FileEntry(
      name: relativePath,
      path: relativePath,
      isDirectory: false,
      size: BigInt.from(bytes.length),
      modifiedAt: modifiedAt,
    );
  }

  @override
  Future<Uint8List> readFile(String relativePath) async => files[relativePath]!;

  @override
  Stream<Uint8List> streamFile(String relativePath) =>
      Stream.value(files[relativePath]!);

  @override
  Future<Uint8List> readRange(
    String relativePath, {
    required int offset,
    required int length,
  }) async {
    final bytes = files[relativePath]!;
    final end = (offset + length).clamp(0, bytes.length);
    return Uint8List.sublistView(bytes, offset, end);
  }

  @override
  Future<bool> testConnection() async => true;

  @override
  Future<void> disconnect() async {}
}

class _MemoryRangeReadSession implements RangeReadSession {
  _MemoryRangeReadSession({
    required this.bytes,
    required this.delay,
    required this.onRead,
    required this.onClose,
  });

  final Uint8List bytes;
  final Duration delay;
  final void Function() onRead;
  final void Function() onClose;

  @override
  int get fileSize => bytes.length;

  bool _closed = false;

  @override
  Future<Uint8List> read({required int offset, required int length}) async {
    if (_closed) throw StateError('closed');
    onRead();
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final end = (offset + length).clamp(0, bytes.length);
    return Uint8List.sublistView(bytes, offset, end);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    onClose();
  }
}

class _PatternFileSource extends FileSource {
  _PatternFileSource({
    required this.sourceId,
    required this.fileSize,
    required this.readDelay,
  });

  @override
  final String sourceId;
  final int fileSize;
  final Duration readDelay;
  final DateTime modifiedAt = DateTime.utc(2026, 1, 1);
  final List<int> readOffsets = [];

  @override
  Future<RangeReadSession> openRangeReadSession(String relativePath) async =>
      _PatternRangeReadSession(
        fileSize: fileSize,
        readDelay: readDelay,
        readOffsets: readOffsets,
      );

  @override
  Future<List<FileEntry>> listDirectory(String relativePath) async => const [];

  @override
  Future<FileEntry?> stat(String relativePath) async => FileEntry(
    name: relativePath,
    path: relativePath,
    isDirectory: false,
    size: BigInt.from(fileSize),
    modifiedAt: modifiedAt,
  );

  @override
  Future<Uint8List> readFile(String relativePath) => throw UnimplementedError();

  @override
  Stream<Uint8List> streamFile(String relativePath) =>
      throw UnimplementedError();

  @override
  Future<Uint8List> readRange(
    String relativePath, {
    required int offset,
    required int length,
  }) => throw UnimplementedError();

  @override
  Future<bool> testConnection() async => true;

  @override
  Future<void> disconnect() async {}
}

class _PatternRangeReadSession implements RangeReadSession {
  _PatternRangeReadSession({
    required this.fileSize,
    required this.readDelay,
    required this.readOffsets,
  });

  @override
  final int fileSize;
  final Duration readDelay;
  final List<int> readOffsets;

  @override
  Future<Uint8List> read({required int offset, required int length}) async {
    readOffsets.add(offset);
    await Future<void>.delayed(readDelay);
    return Uint8List(length);
  }

  @override
  Future<void> close() async {}
}
