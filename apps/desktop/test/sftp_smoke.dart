import 'dart:io';

import 'package:r2drive/engine.dart';
import 'package:r2drive_core/r2drive_core.dart';

import 'mount_fixture.dart';

Future<void> main() async {
  final temp = await Directory.systemTemp.createTemp('r2sftp');
  final engine = Engine(temp);
  final dir = await Directory('${temp.path}/remote').create();
  final hostKey = '${temp.path}/host';
  final userKey = '${temp.path}/user';
  for (final path in [hostKey, userKey]) {
    final generated = await Process.run('ssh-keygen', [
      '-t',
      'ed25519',
      '-f',
      path,
      '-N',
      '',
      '-q',
    ]);
    if (generated.exitCode != 0) {
      throw StateError('Test fixture generation failed.');
    }
  }
  final public = (await File(
    '$hostKey.pub',
  ).readAsString()).split(' ').take(2).join(' ');
  final server = await Process.start('rclone', [
    'serve',
    'sftp',
    dir.path,
    '--config=',
    '--key',
    hostKey,
    '--user',
    'fixture',
    '--pass',
    'local-test',
    '--authorized-keys',
    '$userKey.pub',
    '--addr',
    '127.0.0.1:0',
  ]);
  try {
    final log = await server.stderr
        .transform(const SystemEncoding().decoder)
        .firstWhere((l) => l.contains('127.0.0.1'))
        .timeout(const Duration(seconds: 5));
    final port = int.parse(
      RegExp(r'127.0.0.1:(\d+)').firstMatch(log)!.group(1)!,
    );
    final c = Connection(
      id: newId(),
      provider: Provider.sftp,
      name: 'SFTP',
      host: '127.0.0.1',
      bucket: '',
      access: 'fixture',
      secret: 'local-test',
      port: port,
      hostKey: public,
    );
    await File('${dir.path}/sample').writeAsString('SFTP test');
    await engine.start();
    if ((await engine.list(c, '')).single['Name'] != 'sample') {
      throw StateError('SFTP listing failed.');
    }
    await engine.change(c, 'mkdir', 'new');
    await engine.change(c, 'rmdir', 'new');
    final keyed = Connection.from({
      ...c.json,
      'id': newId(),
      'secret': '',
      'sshKey': await File(userKey).readAsString(),
    });
    if ((await engine.list(keyed, '')).single['Name'] != 'sample') {
      throw StateError('SFTP key listing failed.');
    }
    stdout.writeln(
      'SFTP password, client key, host key, list, mkdir and rmdir passed',
    );
    if (Platform.isMacOS && Platform.environment['R2DRIVE_MOUNT_TEST'] == '1') {
      await engine.mount(keyed, '');
      final point = engine.mounts[keyed.id]!;
      if (await File('$point/sample').readAsString() != 'SFTP test') {
        throw StateError('Mounted SFTP read failed');
      }
      await File('$point/saved.txt').writeAsString('mounted SFTP', flush: true);
      await engine.flush(keyed);
      final remote = File('${dir.path}/saved.txt');
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        if (await remote.exists() &&
            await remote.readAsString() == 'mounted SFTP') {
          break;
        }
      }
      if (await remote.readAsString() != 'mounted SFTP') {
        throw StateError('SFTP write mismatch');
      }
      await waitForWriteback(engine, keyed);
      await engine.eject(keyed);
      stdout.writeln('SFTP mounted read, write-back and eject passed');
    }
  } finally {
    if (engine.mounts.isNotEmpty) {
      throw StateError('Preserving mounted fixture at ${engine.mounts.values}');
    }
    server.kill();
    if (engine.alive) await engine.close();
    await temp.delete(recursive: true);
  }
}
