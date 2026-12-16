import 'dart:convert';
import 'dart:io';

import 'package:r2drive/engine.dart';
import 'package:r2drive/drivers.dart';
import 'package:r2drive_core/r2drive_core.dart';

Future<void> main() async {
  final d = await Directory.systemTemp.createTemp('r2-test');
  final e = Engine(d);
  final store = await Directory('${d.path}/storage/bucket')
      .create(recursive: true);
  final server = await Process.start('rclone', [
    'serve',
    's3',
    store.parent.path,
    '--addr',
    '127.0.0.1:0',
    '--config=',
    '--auth-key',
    'example,example-secret',
  ]);
  try {
    final line = await server.stderr
        .transform(const SystemEncoding().decoder)
        .firstWhere((l) => l.contains('127.0.0.1'))
        .timeout(const Duration(seconds: 5));
    final host = RegExp(r'http://127.0.0.1:\d+').firstMatch(line)!.group(0)!;
    final c = Connection(
      id: newId(),
      provider: Provider.s3,
      name: 'Smoke',
      host: host,
      bucket: 'bucket',
      access: 'example',
      secret: 'example-secret',
      region: 'us-east-1',
    );
    await e.start();
    await e.list(c, '');
    Future<void> check(int job) async {
      for (var i = 0; i < 900; i++) {
        final j = await e.call('job/status', {'jobid': job});
        if (j['finished'] == true) {
          if (j['success'] != true) throw StateError(j['error']);
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      throw StateError('Job stalled');
    }

    final file = File('${d.path}/fixture.txt')
      ..writeAsStringSync('Hello r2Drive');
    await check(await e.transfer(null, file.path, c, 'test.txt'));
    await e.list(c, '');
    final dest = '${d.path}/copy.txt';
    await check(await e.transfer(c, 'test.txt', null, dest));
    if (File(dest).readAsStringSync() != file.readAsStringSync()) {
      throw StateError('Mismatch');
    }
    if (Platform.environment['R2DRIVE_MULTIPART_TEST'] == '1') {
      final large = File('${d.path}/large.bin');
      final handle = await large.open(mode: FileMode.write);
      const length = 128 * 1024 * 1024 + 17;
      const offset = 100 * 1024 * 1024 - 5;
      const marker = 'verify this range';
      try {
        await handle.truncate(length);
        await handle.setPosition(offset);
        await handle.writeString(marker);
      } finally {
        await handle.close();
      }
      await check(await e.transfer(null, large.path, c, 'large.bin'));
      final range = await e.call('operations/getfile', {
        'fs': e.fs(c),
        'remote': 'large.bin',
        'offset': offset,
        'count': marker.length,
        'base64': true,
      });
      if (await File('${store.path}/large.bin').length() != length ||
          utf8.decode(base64Decode(range['result'])) != marker) {
        throw StateError('Large object size or preview range differs.');
      }
      await e.change(c, 'deletefile', 'large.bin');
      stdout.writeln('128 MiB transfer and nonzero preview range passed');
    }
    if (Platform.environment['R2DRIVE_MOUNT_TEST'] == '1') {
      final letter = Platform.isWindows ? driveLetters().first : '';
      await e.mount(c, letter);
      final point = e.mounts[c.id]!;
      stdout.writeln('Mounted at $point');
      if (File('$point/test.txt').readAsStringSync() != 'Hello r2Drive') {
        throw StateError('Volume read failed');
      }
      await File('$point/created.txt')
          .writeAsString('Mounted file', flush: true);
      var blocked = false;
      final pending = (await e.status(c))['diskCache']['uploadsQueued'];
      if (pending > 0) {
        try {
          await e.eject(c);
        } on EngineError {
          blocked = true;
        }
        if (!blocked) throw StateError('Ejected with an outstanding upload.');
        stdout.writeln('Pending write protected');
        await e.flush(c);
      }
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        if (File('${store.path}/created.txt').existsSync() &&
            File('${store.path}/created.txt').readAsStringSync() ==
                'Mounted file') {
          break;
        }
      }
      if (await File('${store.path}/created.txt').readAsString() !=
          'Mounted file') {
        throw StateError('Writeback failed');
      }
      await e.eject(c);
      await e.mount(c, letter);
      if (await File('$point/created.txt').readAsString() != 'Mounted file') {
        throw StateError('Remount failed');
      }
      await e.eject(c);
      final ro = Connection.from({...c.json, 'readOnly': true, 'id': newId()});
      await e.mount(ro, letter);
      final readOnly = (await e.status(ro))['opt']['ReadOnly'];
      var protected = false;
      try {
        await File('$point/no-write.txt').writeAsString('unexpected');
      } on FileSystemException {
        protected = true;
      }
      await e.eject(ro);
      if (readOnly != true || !protected) {
        throw StateError('Read-only mount not applied');
      }
      await e.change(c, 'deletefile', 'created.txt');
      if (!blocked) throw StateError('Test missed writeback window.');
      stdout.writeln('Mounted write, eject and remount passed');
    }
    final url = Uri.parse(await e.link(c, 'test.txt'));
    if (url.queryParameters['X-Amz-Expires'] != '3600') {
      throw StateError('Signed link missing expiration');
    }
    await check(await e.transfer(c, 'test.txt', c, 'copy.txt'));
    await check(await e.transfer(c, 'copy.txt', c, 'moved.txt', move: true));
    await e.change(c, 'deletefile', 'moved.txt');
    await e.change(c, 'deletefile', 'test.txt');
    final left = await e.list(c, "");
    stdout.writeln(left.map((f) => f["Name"]));
    if (left.any((f) => ["test.txt", "created.txt"].contains(f["Name"]))) {
      throw StateError("Delete failed");
    }
    await e.forget(c);
    stdout.writeln('Round trip passed');
  } finally {
    if (e.mounts.isNotEmpty) {
      throw StateError("Fixture is still mounted at ${e.mounts.values}");
    }
    server.kill();
    if (e.alive) await e.close();
    await d.delete(recursive: true);
  }
}
