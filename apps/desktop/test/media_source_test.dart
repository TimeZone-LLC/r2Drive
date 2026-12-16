import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:r2drive/media_source.dart';
import 'package:r2drive/preview.dart';
import 'package:r2drive_core/r2drive_core.dart';

void main() {
  test('Media types and timestamps', () {
    expect(PreviewKind.of('video/REEL.MOV'), PreviewKind.video);
    expect(PreviewKind.of('mix.FLAC'), PreviewKind.audio);
    expect(PreviewKind.of('photo.jpeg'), PreviewKind.image);
    expect(PreviewKind.of('noext'), PreviewKind.other);
    expect(clockTime(const Duration(seconds: 3661)), '1:01:01');
  });

  test('Reads exact ranges including suffixes, and does not read for HEAD or invalid requests', () async {
    final requests = <(int, int)>[];
    final source = await MediaSource.start(4096, '.mp4', (offset, count) async {
      requests.add((offset, count));
      return Uint8List.fromList(
        List.generate(count, (i) => (offset + i) % 256),
      );
    });
    final client = HttpClient()..findProxy = ((_) => 'DIRECT');
    addTearDown(() async {
      client.close(force: true);
      await source.close();
    });
    Future<HttpClientResponse> request(
      String range, {
      String method = 'GET',
      Uri? uri,
    }) async {
      final req = await client.openUrl(method, uri ?? source.uri);
      req.headers.set('Range', 'bytes=$range');
      return req.close();
    }

    final head = await request('0-', method: 'HEAD');
    expect(head.contentLength, 4096);
    await head.drain<void>();
    final wrong = await request('0-', uri: source.uri.resolve('/wrong'));
    expect(wrong.statusCode, 404);
    await wrong.drain<void>();
    for (final invalid in ['4096-', '3-2', '-0', 'x-y']) {
      final res = await request(invalid);
      expect(res.statusCode, 416);
      expect(res.headers.value('Content-Range'), 'bytes */4096');
      await res.drain<void>();
    }
    expect(requests, isEmpty);
    final res = await request('512-515');
    expect(res.statusCode, 206);
    expect(res.headers.value('Content-Range'), 'bytes 512-515/4096');
    expect(await res.expand((e) => e).toList(), [0, 1, 2, 3]);
    expect(await (await request('-3')).expand((e) => e).toList(), [
      253,
      254,
      255,
    ]);
    expect(requests, [(512, 4), (4093, 3)]);
  });

  test(
    'Closing a preview stops an outstanding read and prevents more requests',
    () async {
      final first = Completer<int>(), release = Completer<void>();
      var calls = 0;
      final source = await MediaSource.start(1 << 30, '.mp4', (
        offset,
        count,
      ) async {
        calls++;
        first.complete(count);
        await release.future;
        return Uint8List(count);
      });
      final client = HttpClient()..findProxy = ((_) => 'DIRECT');
      final request = await client.getUrl(source.uri);
      final result = request.close().then<void>(
        (v) => v.drain<void>(),
        onError: (Object _) {},
      );
      expect(await first.future, 1024 * 1024);
      await source.close();
      release.complete();
      await result;
      expect(calls, 1);
      client.close(force: true);
    },
  );
}
