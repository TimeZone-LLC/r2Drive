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
    final writable = Connection.from({...c.json, 'readOnly': false});
    if (writable.shareable || writable.readOnly) {
      throw StateError('Incorrect linked access');
    }
    await engine.connect(writable);
    final input = File('${temp.path}/new.txt')
      ..writeAsStringSync('linked write');
    final job = await engine.transfer(null, input.path, writable, 'new.txt');
    for (var i = 0; i < 150; i++) {
      final status = await engine.call('job/status', {'jobid': job});
      if (status['finished'] == true) {
        if (status['success'] != true) throw StateError('Linked write failed');
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (await File('${root.path}/new.txt').readAsString() != 'linked write') {
      throw StateError('Linked upload mismatch');
    }
    if (Platform.environment['R2DRIVE_MOUNT_TEST'] == '1') {
      await engine.mount(writable, '');
      final point = engine.mounts[c.id]!;
      await File('$point/from-mount.txt')
          .writeAsString('mounted link', flush: true);
      await engine.flush(writable);
      for (var i = 0; i < 60; i++) {
        if (await File('${root.path}/from-mount.txt').exists()) break;
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      if (await File('${root.path}/from-mount.txt').readAsString() !=
          'mounted link') {
        throw StateError('Linked mount mismatch');
      }
      await engine.eject(writable);
      stdout.writeln('Write through linked mount passed');
    }
    await engine.change(writable, 'deletefile', 'new.txt');
    await engine.forget(writable);
    await engine.connect(c);
    try {
      await engine.transfer(null, input.path, c, 'denied.txt');
      throw StateError('Read-only protection disabled');
    } on EngineError {
      if (await File('${root.path}/denied.txt').exists()) rethrow;
    }
    await engine.forget(c);
    stdout.writeln('Linked UI write and return to read-only passed');
    if (await file.readAsString() != 'untouched' ||
        await conf.readAsString() != config) {
      throw StateError('Changed source');
    }
    stdout.writeln('Linked profile connect, read and disconnect passed twice.');
  } finally {
    if (engine.mounts.isNotEmpty) {
      await engine.flush(c);
      for (var i = 0; i < 20 && engine.mounts.isNotEmpty; i++) {
        try {
          await engine.eject(c);
        } on EngineError {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      }
    }
    if (engine.alive) await engine.close();
    await temp.delete(recursive: true);
  }
}
