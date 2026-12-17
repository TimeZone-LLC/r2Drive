import 'dart:convert';
import 'dart:io';

import 'package:r2drive/engine.dart';
import 'package:r2drive/drivers.dart';
import 'package:r2drive_core/r2drive_core.dart';

import 'mount_fixture.dart';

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
  late Connection c;
  Connection? readOnlyDrive;
  try {
    final line = await server.stderr
        .transform(const SystemEncoding().decoder)
        .firstWhere((l) => l.contains('127.0.0.1'))
        .timeout(const Duration(seconds: 5));
    final host = RegExp(r'http://127.0.0.1:\d+').firstMatch(line)!.group(0)!;
    c = Connection(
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
    Future<void> exerciseFiles({String? point}) async {
      final source = Directory('${d.path}/Drop')..createSync();
      Directory('${source.path}/empty').createSync();
      Directory('${source.path}/nested').createSync();
      File('${source.path}/nested/notes ü.txt').writeAsStringSync('dropped');
      await e.change(c, 'mkdir', 'Inbox');
      await check(
        await e.transfer(null, source.path, c, 'Inbox/Drop', directory: true),
      );
      await check(
        await e.transfer(
          c,
          'Inbox/Drop',
          c,
          'Inbox/Moved',
          directory: true,
          move: true,
        ),
      );
      if ((await e.list(c, 'Inbox')).any((r) => r['Name'] == 'Drop')) {
        throw StateError('Move left the source folder behind');
      }
      await check(
        await e.transfer(
          c,
          'Inbox/Moved',
          c,
          'Inbox/Drop',
          directory: true,
          move: true,
        ),
      );
      final rows = await e.list(c, 'Inbox/Drop', recursive: true);
      if (!rows.any((r) => r['Path'] == 'Inbox/Drop/nested/notes ü.txt') ||
          !rows.any((r) => r['Path'] == 'Inbox/Drop/empty' && r['IsDir'])) {
        throw StateError('Dropped tree differs: $rows');
      }
      await check(
        await e.transfer(
          c,
          'Inbox/Drop/nested/notes ü.txt',
          c,
          'Inbox/Drop/renamed.txt',
          move: true,
        ),
      );
      await check(
        await e.transfer(c, 'Inbox/Drop/renamed.txt', c, 'Inbox/copy.txt'),
      );
      final download = '${d.path}/read-back.txt';
      await check(await e.transfer(c, 'Inbox/copy.txt', null, download));
      if (File(download).readAsStringSync() != 'dropped') {
        throw StateError('Download differs');
      }
      File(download).deleteSync();
      if (point != null) {
        if (await File('$point/Inbox/copy.txt').readAsString() != 'dropped') {
          throw StateError('UI upload invisible on mount');
        }
        await File('$point/Inbox/native.txt')
            .writeAsString('from Finder', flush: true);
        if (!(await e.list(c, 'Inbox')).any((r) => r['Name'] == 'native.txt')) {
          throw StateError('Mounted write invisible in browser');
        }
        await e.flush(c);
        for (var i = 0; i < 60; i++) {
          if (await File('${store.path}/Inbox/native.txt').exists() &&
              await File('${store.path}/Inbox/copy.txt').exists()) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        if (await File('${store.path}/Inbox/native.txt').readAsString() !=
                'from Finder' ||
            await File('${store.path}/Inbox/copy.txt').readAsString() !=
                'dropped') {
          throw StateError('Cloud write mismatch');
        }
        await e.change(c, 'deletefile', 'Inbox/native.txt');
      }
      await e.change(c, 'deletefile', 'Inbox/copy.txt');
      await e.change(c, 'deletefile', 'Inbox/Drop/renamed.txt');
      for (final dir in [
        'Inbox/Drop/empty',
        'Inbox/Drop/nested',
        'Inbox/Drop',
        'Inbox',
      ]) {
        if ((await e.list(c, parent(dir))).any((r) => r['Path'] == dir)) {
          final files = await e.list(c, dir);
          for (final item in files.where((r) => r['Name'].startsWith('._'))) {
            await e.change(c, 'deletefile', item['Path']);
          }
          await e.change(c, 'rmdir', dir);
        }
      }
      stdout.writeln(
        'Folder upload, empty folders, rename, copy, download and delete passed (mounted=${point != null})',
      );
    }

    await exerciseFiles();
    if (Platform.environment['R2DRIVE_MOUNT_TEST'] == '1') {
      final letter = Platform.isWindows ? driveLetters().first : '';
      await e.mount(c, letter);
      final point = e.mounts[c.id]!;
      stdout.writeln('Mounted at $point');
      if (File('$point/test.txt').readAsStringSync() != 'Hello r2Drive') {
        throw StateError('Volume read failed');
      }
      await exerciseFiles(point: point);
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
      await waitForWriteback(e, c);
      stdout.writeln('Write-back complete. Ejecting the volume.');
      await e.eject(c);
      stdout.writeln('Remounting the same drive.');
      await e.mount(c, letter);
      await e.workspaceFs(c);
      if (await File('$point/created.txt').readAsString() != 'Mounted file') {
        throw StateError('Remount failed');
      }
      stdout.writeln('Remounted file verified. Ejecting again.');
      await e.eject(c);
      stdout.writeln('Mounting read-only.');
      final ro = Connection.from({...c.json, 'readOnly': true, 'id': newId()});
      readOnlyDrive = ro;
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
  } catch (error, stack) {
    // Keep the actual failing operation visible if teardown also fails.
    stderr.writeln('Storage fixture failed before cleanup: $error\n$stack');
    rethrow;
  } finally {
    for (final drive in [c, ?readOnlyDrive]) {
      if (!e.mounts.containsKey(drive.id)) continue;
      if (!drive.readOnly) await e.flush(drive);
      for (var i = 0; i < 12 && e.mounts.containsKey(drive.id); i++) {
        try {
          await e.eject(drive);
        } on EngineError {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
    }
    if (e.mounts.isNotEmpty) {
      throw StateError("Fixture is still mounted at ${e.mounts.values}");
    }
    server.kill();
    if (e.alive) await e.close();
    await d.delete(recursive: true);
  }
}
