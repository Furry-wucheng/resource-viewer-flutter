import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../../shared/file_source/file_source.dart';
import 'video_segment_cache_service.dart';

class VideoStreamHandle {
  const VideoStreamHandle({required this.token, required this.uri});

  final String token;
  final Uri uri;
}

class _VideoStreamEntry {
  _VideoStreamEntry({
    required this.relativePath,
    required this.fileSize,
    required this.cacheSession,
  });

  final String relativePath;
  final int fileSize;
  final VideoSegmentCacheSession cacheSession;
}

class _ByteRange {
  const _ByteRange({required this.start, required this.end});

  final int start;
  final int end;

  int get length => end - start + 1;
}

/// Local HTTP bridge for media_kit playback of non-local FileSource videos.
class VideoStreamService {
  VideoStreamService({VideoSegmentCacheService? cacheService, Random? random})
    : _cacheService = cacheService ?? VideoSegmentCacheService(),
      _ownsCacheService = cacheService == null,
      _random = random ?? Random.secure();

  final VideoSegmentCacheService _cacheService;
  final bool _ownsCacheService;
  final Random _random;
  final Map<String, _VideoStreamEntry> _entries = {};
  HttpServer? _server;

  Future<VideoStreamHandle> register({
    required FileSource fileSource,
    required String relativePath,
    required int fileSize,
    DateTime? modifiedAt,
  }) async {
    final stat = fileSize <= 0 || modifiedAt == null
        ? await fileSource.stat(relativePath)
        : null;
    var resolvedFileSize = fileSize;
    if (resolvedFileSize <= 0) {
      resolvedFileSize = stat?.size?.toInt() ?? 0;
    }
    if (resolvedFileSize <= 0) {
      throw ArgumentError.value(
        resolvedFileSize,
        'fileSize',
        'must be positive',
      );
    }
    final cacheSession = await _cacheService.openSession(
      fileSource: fileSource,
      relativePath: relativePath,
      fileSize: resolvedFileSize,
      modifiedAt: modifiedAt ?? stat?.modifiedAt,
    );
    late final HttpServer server;
    try {
      server = await _ensureServer();
    } catch (_) {
      await cacheSession.close();
      rethrow;
    }
    final token = _newToken();
    _entries[token] = _VideoStreamEntry(
      relativePath: relativePath,
      fileSize: cacheSession.fileSize,
      cacheSession: cacheSession,
    );
    return VideoStreamHandle(
      token: token,
      uri: Uri(
        scheme: 'http',
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        pathSegments: ['video', token],
      ),
    );
  }

  Future<void> revoke(VideoStreamHandle handle) async {
    final entry = _entries.remove(handle.token);
    await entry?.cacheSession.close();
  }

  Future<void> dispose() async {
    final entries = _entries.values.toList();
    _entries.clear();
    await Future.wait(entries.map((entry) => entry.cacheSession.close()));
    final server = _server;
    _server = null;
    await server?.close(force: true);
    if (_ownsCacheService) await _cacheService.dispose();
  }

  Future<HttpServer> _ensureServer() async {
    final current = _server;
    if (current != null) return current;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    unawaited(_serve(server));
    return server;
  }

  Future<void> _serve(HttpServer server) async {
    await for (final request in server) {
      unawaited(_handleRequest(request));
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      final token = _tokenFromPath(request.uri);
      final entry = token == null ? null : _entries[token];
      if (entry == null) {
        await _closeText(request.response, HttpStatus.notFound, 'not found');
        return;
      }
      if (request.method != 'GET' && request.method != 'HEAD') {
        await _closeText(
          request.response,
          HttpStatus.methodNotAllowed,
          'method not allowed',
        );
        return;
      }

      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      final hasRange = rangeHeader != null && rangeHeader.isNotEmpty;
      final range = _parseRange(rangeHeader, entry.fileSize);
      if (range == null) {
        await _closeRangeNotSatisfiable(request.response, entry.fileSize);
        return;
      }

      final response = request.response;
      response.statusCode = hasRange
          ? HttpStatus.partialContent
          : HttpStatus.ok;
      response.headers
        ..set(HttpHeaders.acceptRangesHeader, 'bytes')
        ..set(HttpHeaders.contentTypeHeader, _contentType(entry.relativePath))
        ..set(HttpHeaders.contentLengthHeader, range.length);
      if (hasRange) {
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes ${range.start}-${range.end}/${entry.fileSize}',
        );
      }

      if (request.method == 'HEAD') {
        await response.close();
        return;
      }

      await for (final chunk in entry.cacheSession.streamRange(
        offset: range.start,
        length: range.length,
      )) {
        response.add(chunk);
        // HttpResponse.add 本身不提供可等待的背压；逐段 flush 可在 mpv
        // 关闭旧 Range 请求（例如 seek）后尽快中止远端读取。
        await response.flush();
      }
      await response.close();
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {
        // 客户端已断开时无需再次处理。
      }
    }
  }

  String? _tokenFromPath(Uri uri) {
    final segments = uri.pathSegments;
    if (segments.length != 2 || segments.first != 'video') return null;
    return segments[1];
  }

  _ByteRange? _parseRange(String? header, int fileSize) {
    if (fileSize <= 0) return null;
    if (header == null || header.isEmpty) {
      return _ByteRange(start: 0, end: fileSize - 1);
    }
    if (!header.startsWith('bytes=') || header.contains(',')) return null;

    final spec = header.substring('bytes='.length);
    final dash = spec.indexOf('-');
    if (dash < 0) return null;

    final startText = spec.substring(0, dash);
    final endText = spec.substring(dash + 1);

    if (startText.isEmpty) {
      final suffixLength = int.tryParse(endText);
      if (suffixLength == null || suffixLength <= 0) return null;
      final length = min(suffixLength, fileSize);
      return _ByteRange(start: fileSize - length, end: fileSize - 1);
    }

    final start = int.tryParse(startText);
    if (start == null || start < 0 || start >= fileSize) return null;

    final end = endText.isEmpty ? fileSize - 1 : int.tryParse(endText);
    if (end == null || end < start) return null;

    return _ByteRange(start: start, end: min(end, fileSize - 1));
  }

  Future<void> _closeRangeNotSatisfiable(
    HttpResponse response,
    int fileSize,
  ) async {
    response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
    response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$fileSize');
    await response.close();
  }

  Future<void> _closeText(
    HttpResponse response,
    int statusCode,
    String message,
  ) async {
    response.statusCode = statusCode;
    final bytes = utf8.encode(message);
    response.headers
      ..set(HttpHeaders.contentTypeHeader, 'text/plain; charset=utf-8')
      ..set(HttpHeaders.contentLengthHeader, bytes.length);
    response.add(bytes);
    await response.close();
  }

  String _contentType(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.mp4') || lower.endsWith('.m4v')) return 'video/mp4';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.mkv')) return 'video/x-matroska';
    if (lower.endsWith('.avi')) return 'video/x-msvideo';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    return 'application/octet-stream';
  }

  String _newToken() {
    while (true) {
      final bytes = List<int>.generate(18, (_) => _random.nextInt(256));
      final token = base64Url.encode(bytes).replaceAll('=', '');
      if (!_entries.containsKey(token)) return token;
    }
  }
}
