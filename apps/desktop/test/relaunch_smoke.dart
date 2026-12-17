import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:r2drive/engine.dart';
import 'package:r2drive_core/r2drive_core.dart';

import 'mount_fixture.dart';

/// The child represents the desktop process. Its private pipe substitutes
/// for the encrypted recovery record so the test never needs the OS keychain.
Future<void> main(List<String> arguments) async {
  if (arguments.isNotEmpty) {
    final seed = jsonDecode(await utf8.decoder.bind(stdin).join());
    final engine = Engine(Directory(seed['path']));
    final connection = Connection.from(seed['connection']);
    await engine.start();
    await engine.connect(connection);
    stdout.writeln(jsonEncode(engine.recoveryRecord));
    await stdout.flush();
    if (seed['mount']) {
      await engine.mount(connection, '');
      await File('${engine.mounts[connection.id]}/pending.txt')
          .writeAsString('queued before restart', flush: true);
    }
    stdout.writeln('ready');
    await stdout.flush();
    await Future<void>.delayed(const Duration(minutes: 2));
    return;
  }
  final useMount =
      Platform.isMacOS && Platform.environment['R2DRIVE_MOUNT_TEST'] == '1';
  final state = await Directory.systemTemp.createTemp('r2-relaunch-');
  final store = await Directory('${state.path}/fixture/bucket')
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
  final replacement = Engine(state);
  Process? client;
  try {
    final line = await server.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .firstWhere((s) => s.contains('127.0.0.1'))
        .timeout(const Duration(seconds: 5));
    final drive = Connection(
      id: newId(),
      provider: Provider.s3,
      name: 'Restart fixture',
      host: RegExp(r'http://127\.0\.0\.1:\d+').firstMatch(line)!.group(0)!,
      bucket: 'bucket',
      access: 'example',
      secret: 'example-secret',
      region: 'us-east-1',
    );
    client = await Process.start(Platform.resolvedExecutable, [
      Platform.script.toFilePath(),
      'child',
    ]);
    client.stderr.drain<void>();
    client.stdin.write(
      jsonEncode({
        'connection': drive.json,
        'path': state.path,
        'mount': useMount,
      }),
    );
    await client.stdin.close();
    final lines = StreamIterator(
      client.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    if (!await lines.moveNext()) {
      throw StateError('Could not initialize the desktop fixture.');
    }
    final record = jsonDecode(lines.current);
    final ready = await lines.moveNext().timeout(const Duration(seconds: 40));
    await lines.cancel();
    client.kill(ProcessSignal.sigkill);
    await client.exitCode;
    await replacement.start(previous: record, drives: [drive]);
    if (!replacement.resumed ||
        replacement.execution != record['execution'] ||
        !replacement.configured.contains(drive.id)) {
      throw StateError('Expected reuse of the existing storage process');
    }
    if (!ready) throw StateError('Child failed to create the fixture.');
    if (useMount) {
      if (replacement.mounts[drive.id] == null ||
          replacement.volumes[drive.id]?.attached != true) {
        throw StateError('Did not recover volume');
      }
      if (!(await replacement.list(
        drive,
        '',
      )).any((row) => row['Name'] == 'pending.txt')) {
        throw StateError('Mounted UI failed to reconnect');
      }
      final target = File('${store.path}/pending.txt');
      for (var i = 0; i < 100; i++) {
        if (target.existsSync() &&
            target.readAsStringSync() == 'queued before restart') {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (await target.readAsString() != 'queued before restart') {
        throw StateError('Lost pending file');
      }
      await waitForWriteback(replacement, drive);
      final result = await Process.run('/sbin/umount', [
        replacement.mounts[drive.id]!,
      ]);
      if (result.exitCode != 0 || !await replacement.reconcile(drive)) {
        throw StateError('Missed external eject');
      }
    }
    await replacement.list(drive, '');
    stdout.writeln(
      'Recovered storage process${useMount ? ", mounted volume, pending file and external eject" : ""}',
    );
  } finally {
    client?.kill();
    if (replacement.mounts.isNotEmpty) {
      throw StateError('Check temporary volume before cleaning ${state.path}');
    }
    if (replacement.alive) await replacement.close();
    server.kill();
    await state.delete(recursive: true);
  }
}
