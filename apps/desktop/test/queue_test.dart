import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:r2drive/engine.dart';
import 'package:r2drive/drivers.dart';
import 'package:r2drive/jobs.dart';
import 'package:r2drive/vault.dart';
import 'package:r2drive_core/r2drive_core.dart';
import 'package:sodium/sodium_sumo.dart';

void main() {
  test('Windows letter selection excludes assigned drives', () {
    expect(freeLetters(0).first, 'R:');
    expect(freeLetters(0).length, 23);
    expect(freeLetters(1 << 17), isNot(contains('R:')));
    expect(freeLetters(0x3ffffff), isEmpty);
  });
  test(
    'Windows eject waits for the same drive letter to become free',
    () async {
      var calls = 0;
      await waitForLetter('R:', () => ++calls == 2 ? ['S:'] : ['R:', 'S:']);
      expect(calls, 13);
    },
  );
  late Vault vault;
  late Engine engine;
  late Directory folder;
  late Connection c;
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('transfer-');
    engine = Engine(folder);
    vault = Vault.memory(await SodiumSumoInit.init());
    c = Connection(
      id: newId(),
      provider: Provider.aws,
      name: 'Test',
      bucket: 'fixture',
      host: '',
      access: 'fixture',
      secret: 'test',
    );
  });
  tearDown(() async {
    vault.close();
    if (engine.alive) await engine.close();
    await folder.delete(recursive: true);
  });
  test('Migrates once, preserves ordering and authenticates job rows', () {
    vault.save('jobs', [
      {'source': 'private.txt', 'state': 'Complete'},
      {'source': 'old.txt', 'state': 'Copying', 'job': 1},
    ]);
    final queue = Transfers(engine, vault, [c], () {});
    expect(queue.jobs.last['state'], 'Interrupted');
    expect(vault.read('jobs'), isNull);
    expect(vault.loadJobs().map((j) => j['source']), [
      'private.txt',
      'old.txt',
    ]);
    expect(
      vault.db.select('SELECT * FROM vault').toString(),
      isNot(contains('private.txt')),
    );
    queue.clearHistory();
    expect(vault.loadJobs(), isEmpty);
  });
  test(
    'Mounted sources preserve drive identity and reject recursive drops',
    () async {
      final queue = Transfers(engine, vault, [c], () {});
      final root = await Directory('${folder.path}/mounted').create();
      final tree = await Directory('${root.path}/album').create();
      final file = await File('${tree.path}/notes.txt')
          .writeAsString('fixture');
      engine.mounts[c.id] = root.path;
      final uploads = await queue.uploads([file.path, file.path], c, 'inbox');
      expect(uploads.single.from, same(c));
      expect(uploads.single.source, 'album/notes.txt');
      expect(uploads.single.target, 'inbox/notes.txt');
      expect(uploads.single.move, isFalse);
      for (final parent in [root, folder]) {
        await expectLater(
          queue.uploads([parent.path], c, ''),
          throwsA(isA<EngineError>()),
        );
      }
      final nested = await queue.uploads([tree.path], c, 'album/subdir');
      expect(() => queue.enqueue(nested), throwsA(isA<EngineError>()));
      engine.disconnected.add(c.id);
      expect(() => queue.enqueue(uploads), throwsA(isA<EngineError>()));
      expect(vault.loadJobs(), isEmpty);
    },
    skip: Platform.isWindows,
  ); // Windows mounts are drive letters.

  test('Duplicate destinations fail as a batch and pause persists', () {
    final queue = Transfers(engine, vault, [c], () {});
    final item = TransferRequest(null, 'a', c, 'A');
    expect(() => queue.enqueue([item, item]), throwsA(isA<EngineError>()));
    expect(vault.loadJobs(), isEmpty);
    queue.configure(count: 6, pause: true, conflicts: Collision.replace);
    expect(
      () => queue.enqueue([item, TransferRequest(c, 'A', c, 'B', move: true)]),
      throwsA(isA<EngineError>()),
    );
    queue.enqueue([item, TransferRequest(c, 'C', c, 'B', move: true)]);
    expect(queue.jobs.first['collision'], 'fail');
    final next = Transfers(engine, vault, [c], () {});
    expect(next.concurrency, 6);
    expect(next.paused, true);
    expect(next.jobs.every((j) => j['state'] == 'Interrupted'), true);
  });
  test(
    'A retry cannot race a folder copy or restore an overwrite preference',
    () async {
      final queue = Transfers(engine, vault, [c], () {});
      queue.configure(conflicts: Collision.replace);
      queue.enqueue([TransferRequest(null, '/data/file', c, 'target/file')]);
      final file = queue.jobs.single;
      await queue.stop(file);
      queue.configure(conflicts: Collision.fail);
      queue.enqueue([
        TransferRequest(null, '/new', c, 'target', directory: true),
      ]);
      expect(() => queue.retry(file), throwsA(isA<EngineError>()));
      expect(file['state'], 'Canceled');
      await queue.stop(queue.jobs.first);
      queue.retry(file);
      expect(file['collision'], 'fail');
    },
  );
  test('Only identical rclone executions can resume active jobs', () {
    engine.resumed = true;
    engine.execution = 'new';
    vault.updateJobs([
      for (final run in ['old', 'new'])
        {'id': newId(), 'state': 'Copying', 'job': 42, 'execution': run},
    ]);
    final queue = Transfers(engine, vault, [c], () {});
    expect(queue.jobs.map((j) => j['state']), ['Copying', 'Interrupted']);
  });
  test('Real queue retains a running job on relaunch and checks copy collisions', () async {
    final bucket = await Directory('${folder.path}/root/bucket')
        .create(recursive: true);
    final server = await Process.start('rclone', [
      'serve',
      's3',
      bucket.parent.path,
      '--config=',
      '--addr',
      '127.0.0.1:0',
      '--auth-key',
      'example,example-secret',
    ]);
    try {
      final line = await server.stderr
          .transform(const SystemEncoding().decoder)
          .firstWhere((s) => s.contains('127.0.0.1'))
          .timeout(const Duration(seconds: 5));
      c = Connection(
        id: newId(),
        provider: Provider.s3,
        name: 'Local',
        host: RegExp(r'http://127\.0\.0\.1:\d+').firstMatch(line)!.group(0)!,
        bucket: 'bucket',
        access: 'example',
        secret: 'example-secret',
        region: 'us-east-1',
      );
      // Flutter tests run outside the .app. Use the same fixture executable
      // as the local S3 server while keeping Store runtime lookup bundle-only.
      await engine.start(executable: 'rclone');
      final input = File('${folder.path}/doc.txt')
        ..writeAsStringSync('version one');
      final copy = TransferRequest(null, input.path, c, 'doc.txt');
      var queue = Transfers(engine, vault, [c], () {});
      Future<String> finish() async {
        for (var i = 0; i < 120; i++) {
          await queue.tick();
          final job = queue.jobs.first;
          if (!queue.active(job)) return job['state'];
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        throw StateError('Transfer stalled');
      }

      queue.enqueue([copy]);
      expect(await finish(), 'Complete');
      final actual = File('${bucket.path}/doc.txt');
      expect(actual.readAsStringSync(), 'version one');
      input.writeAsStringSync('a longer version two');
      queue.enqueue([copy]);
      expect(await finish(), 'Failed');
      expect(actual.readAsStringSync(), 'version one');
      queue.configure(conflicts: Collision.skip);
      queue.enqueue([copy]);
      expect(await finish(), 'Complete');
      expect(actual.readAsStringSync(), 'version one');
      queue.configure(conflicts: Collision.replace);
      queue.enqueue([copy]);
      expect(await finish(), 'Complete');
      expect(actual.readAsStringSync(), 'a longer version two');
      final other = TransferRequest(c, 'doc.txt', c, 'copy.txt');
      queue.enqueue([other]);
      final job = queue.jobs.first;
      job.addAll({
        'job': await engine.transfer(c, 'doc.txt', c, 'copy.txt'),
        'execution': engine.execution,
        'state': 'Copying',
      });
      vault.updateJobs([job]);
      final replacement = Engine(folder);
      await replacement.start(previous: engine.recoveryRecord, drives: [c]);
      engine = replacement;
      queue = Transfers(engine, vault, [c], () {});
      expect(await finish(), 'Complete');
      queue.enqueue([TransferRequest(c, 'doc.txt', c, 'copy.txt', move: true)]);
      expect(await finish(), 'Failed');
      expect(actual.existsSync(), true);
    } finally {
      server.kill();
    }
  }, skip: Platform.environment['R2DRIVE_TEST_ENGINE'] != '1');
}
