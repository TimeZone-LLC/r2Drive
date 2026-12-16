import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:r2drive_core/r2drive_core.dart';

typedef ReadPart = Future<Uint8List> Function(int start, int count);

/// Serve one file to the native decoder. Each preview owns an unguessable URL
/// and a loopback listener which is closed when switching files or dismissing.
class MediaSource {
  final HttpServer _server;
  final ReadPart _read;
  final int size;
  final Uri uri;
  bool _closed = false;

  MediaSource._(this._server, this._read, this.size, this.uri);

  static Future<MediaSource> start(
    int size,
    String extension,
    ReadPart read,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final uri = Uri.http('127.0.0.1:${server.port}', '/${newId()}$extension');
    final source = MediaSource._(server, read, size, uri);
    server.listen(source._handle);
    return source;
  }

  Future<void> close() async {
    _closed = true;
    await _server.close(force: true);
  }

  (int, int)? _bounds(String? range) {
    if (size <= 0) return null;
    if (range == null) return (0, size - 1);
    final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range.trim());
    if (m == null) return null;
    if (m[1]!.isEmpty) {
      final count = int.tryParse(m[2]!);
      if (count == null || count == 0) return null;
      return (max(0, size - count), size - 1);
    }
    final start = int.tryParse(m[1]!);
    final end = m[2]!.isEmpty ? size - 1 : int.tryParse(m[2]!);
    if (start == null || end == null || start >= size || end < start) {
      return null;
    }
    return (start, min(end, size - 1));
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      if (_closed ||
          request.uri.path != uri.path ||
          !['GET', 'HEAD'].contains(request.method)) {
        response.statusCode = 404;
        return;
      }
      response.headers.set('Accept-Ranges', 'bytes');
      response.headers.set('Cache-Control', 'no-store');
      response.headers.contentType = ContentType.binary;
      final range = request.headers.value('range');
      final bounds = _bounds(range);
      if (bounds == null) {
        response.statusCode = 416;
        response.headers.set('Content-Range', 'bytes */$size');
        return;
      }
      var (start, end) = bounds;
      if (range != null) {
        response.statusCode = 206;
        response.headers.set('Content-Range', 'bytes $start-$end/$size');
      }
      response.contentLength = end - start + 1;
      if (request.method == 'HEAD') return;
      var canceled = false;
      response.done.then(
        (_) => canceled = true,
        onError: (Object _) => canceled = true,
      );
      while (!_closed && !canceled && start <= end) {
        final count = min(1024 * 1024, end - start + 1);
        final data = await _read(start, count);
        if (_closed || canceled) break;
        if (data.isEmpty || data.length > count) throw const FormatException();
        response.add(data);
        await response.flush();
        start += data.length;
      }
    } catch (_) {
      try {
        (await response.detachSocket(writeHeaders: false)).destroy();
      } catch (_) {
        /* The player may already have closed the stream on seek. */
      }
    } finally {
      try {
        await response.close();
      } catch (_) {
        /* Interrupted reads are expected. */
      }
    }
  }
}
