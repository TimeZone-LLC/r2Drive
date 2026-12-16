import 'dart:io';

import 'package:r2drive/engine.dart';
import 'package:r2drive_core/r2drive_core.dart';

Future<void> main() async {
  final temp = await Directory.systemTemp.createTemp('linked-');
  final conf = File('${temp.path}/test.conf');
  final root = await Directory('${temp.path}/fixture').create();
  final file = File('${root.path}/sample.txt')..writeAsStringSync('untouched');
  final config = '[sample]\ntype = alias\nremote = ${temp.path}\n';
  await conf.writeAsString(config);
  final engine = Engine(temp, profileConfig: conf.path);
  final c = Connection(
    id: newId(),
    provider: Provider.r2,
    name: 'Local',
    host: 'a' * 32,
    access: '',
    secret: '',
    bucket: 'fixture',
    readOnly: true,
    localProfile: 'sample',
  );
  try {
    await engine.start();
    for (var i = 0; i < 2; i++) {
      final rows = await engine.list(c, '');
      if (rows.single['Name'] != 'sample.txt') {
        throw StateError('Expected a file');
      }
      if (Platform.environment['R2DRIVE_MOUNT_TEST'] == '1') {
        await engine.mount(c, '');
        if (await File('${engine.mounts[c.id]}/sample.txt').readAsString() !=
            'untouched') {
          throw StateError('Read failed');
        }
        await engine.eject(c);
      }
      await engine.forget(c);
      if (engine.configured.contains(c.id)) throw StateError('Still connected');
    }
    if (await file.readAsString() != 'untouched' ||
        await conf.readAsString() != config) {
      throw StateError('Changed source');
    }
    stdout.writeln('Linked profile connect, read and disconnect passed twice.');
  } finally {
    if (engine.alive) await engine.close();
    await temp.delete(recursive: true);
  }
}
