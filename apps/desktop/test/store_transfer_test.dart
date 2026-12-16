import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:r2drive/engine.dart';
import 'package:r2drive/jobs.dart';
import 'package:r2drive/store_transfer.dart';
import 'package:r2drive_core/r2drive_core.dart';

void main() {
  late Directory picked;
  const sample = Connection.sample();
  setUp(() async {
    picked = await Directory.systemTemp.createTemp('r2-picked-');
  });
  tearDown(() async => picked.delete(recursive: true));

  Future<StoreTransfer> stage(Json job) async {
    final value = await StoreTransfer.create(job);
    addTearDown(() => value.discard(job));
    return value;
  }

  test('Only job scratch folders can be resumed', () {
    expect(
      () => StoreTransfer.resume({'stage': '../r2-transfer-x'}),
      throwsA(isA<EngineError>()),
    );
    expect(
      () => StoreTransfer.resume({'stage': 'r2-transfer-x/other'}),
      throwsA(isA<EngineError>()),
    );
    expect(StoreTransfer.resume({}), isNull);
  });

  test(
    'Upload copies an independent folder and preserves empty subfolders',
    () async {
      final original = File(p.join(picked.path, 'sample.jpg'))
        ..writeAsStringSync('original');
      Directory(p.join(picked.path, 'empty')).createSync();
      final job = TransferRequest(
        null,
        picked.path,
        sample,
        'photos',
        directory: true,
      ).record(Collision.fail);
      final transfer = await stage(job);
      await transfer.prepare(job);
      original.writeAsStringSync('changed');
      expect(
        File(p.join(transfer.payload, 'sample.jpg')).readAsStringSync(),
        'original',
      );
      expect(Directory(p.join(transfer.payload, 'empty')).existsSync(), isTrue);
      await transfer.discard(job);
      expect(job.containsKey('stage'), isFalse);
      expect(transfer.folder.existsSync(), isFalse);
      expect(original.readAsStringSync(), 'changed');
    },
  );

  if (!Platform.isWindows) {
    test('An upload cannot walk through a symbolic link', () async {
      final source = Directory(p.join(picked.path, 'source'))..createSync();
      final secret = File(p.join(picked.path, 'outside'))
        ..writeAsStringSync('private');
      Link(p.join(source.path, 'shortcut')).createSync(secret.path);
      final job = TransferRequest(
        null,
        source.path,
        sample,
        'target',
        directory: true,
      ).record(Collision.fail);
      final transfer = await stage(job);
      await expectLater(transfer.prepare(job), throwsA(isA<EngineError>()));
      expect(File(p.join(transfer.payload, 'shortcut')).existsSync(), isFalse);
    });
  }

  if (Platform.isMacOS) {
    for (final directory in [false, true]) {
      test('Download publishes once, directory=$directory', () async {
        final target = p.join(picked.path, 'sample ü');
        final job = TransferRequest(
          sample,
          'object',
          null,
          target,
          directory: directory,
        ).record(Collision.fail);
        final transfer = await stage(job);
        await transfer.prepare(job);
        if (directory) Directory(transfer.payload).createSync();
        File(directory ? p.join(transfer.payload, 'item') : transfer.payload)
            .writeAsStringSync('content');
        await StoreTransfer.resume(job)!.publish(job);
        expect(
          File(directory ? p.join(target, 'item') : target).readAsStringSync(),
          'content',
        );
        await transfer.discard(job);
        expect(transfer.folder.existsSync(), isFalse);
      });

      test(
        'A destination created during transfer survives, directory=$directory',
        () async {
          final target = p.join(picked.path, 'mine');
          final job = TransferRequest(
            sample,
            'object',
            null,
            target,
            directory: directory,
          ).record(Collision.replace);
          final transfer = await stage(job);
          await transfer.prepare(job);
          if (directory) {
            Directory(transfer.payload).createSync();
            File(p.join(transfer.payload, 'item'))
                .writeAsStringSync('incoming');
            Directory(target).createSync();
          } else {
            File(transfer.payload).writeAsStringSync('incoming');
            File(target).writeAsStringSync('mine');
          }
          await expectLater(transfer.publish(job), throwsA(isA<EngineError>()));
          await expectLater(transfer.prepare(job), throwsA(isA<EngineError>()));
          if (directory) {
            expect(Directory(target).listSync(), isEmpty);
          } else {
            expect(File(target).readAsStringSync(), 'mine');
          }
        },
      );
    }
  }
}
