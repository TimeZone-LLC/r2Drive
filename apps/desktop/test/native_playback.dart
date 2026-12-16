// Standalone macOS target. Uses only disposable fixtures and an in-memory vault.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:r2drive/edition.dart';
import 'package:r2drive/engine.dart';
import 'package:r2drive/jobs.dart';
import 'package:r2drive/preview.dart';
import 'package:r2drive/vault.dart';
import 'package:r2drive_core/r2drive_core.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:window_manager/window_manager.dart';

Future<T> waitFor<T extends Widget>() async {
  for (var i = 0; i < 150; i++) {
    T? result;
    void visit(Element e) {
      if (e.widget is T) result = e.widget as T;
      e.visitChildren(visit);
    }

    final root = WidgetsBinding.instance.rootElement;
    if (root != null) visit(root);
    if (result != null) return result as T;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('Preview never displayed $T');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  await windowManager.setSize(const Size(320, 320));
  bool renderError = false;
  FlutterError.onError = (details) {
    renderError = true;
    FlutterError.presentError(details);
  };
  MediaKit.ensureInitialized();
  final local = macStore
      ? await Directory.systemTemp.createTemp('r2-qa-')
      : null;
  final path = local?.path ?? Platform.environment['R2DRIVE_FIXTURES']!;
  final engine = Engine(Directory(path), profileConfig: '$path/profile.conf');
  final drive = macStore
      ? Connection(
          id: newId(),
          provider: Provider.s3,
          name: 'Sandbox test',
          host: 'http://127.0.0.1:${const int.fromEnvironment("FIXTURE_PORT")}',
          bucket: 'media',
          region: 'us-east-1',
          access: 'example',
          secret: 'example-secret',
        )
      : Connection(
          id: '${'a' * 23}-', // Regression for rclone config name validation.
          provider: Provider.r2,
          name: 'Sample',
          host: 'a' * 32,
          bucket: 'media',
          access: '',
          secret: '',
          readOnly: true,
          localProfile: 'sample',
        );
  var success = false;
  try {
    await engine.start();
    if (local != null) {
      final sample = File('${local.path}/upload.txt')
        ..writeAsStringSync('Store fixture');
      final copy = File('${local.path}/download.txt');
      final key = '${drive.id}.txt';
      final vault = Vault.memory(await SodiumSumoInit.init());
      final queue = Transfers(engine, vault, [drive], () {});
      try {
        await checkQueue(queue, TransferRequest(null, sample.path, drive, key));
        await checkQueue(queue, TransferRequest(drive, key, null, copy.path));
      } finally {
        queue.dispose();
        vault.close();
      }
      if (copy.readAsStringSync() != sample.readAsStringSync()) {
        throw StateError('Downloaded content differs');
      }
      await engine.change(drive, 'deletefile', key);
      await engine.forget(drive);
      await engine.connect(drive);
      stdout.writeln('Sandbox transfer and reconnection passed');
    }
    for (final source in [drive, if (macStore) const Connection.sample()]) {
      final items = await engine.list(source, '');
      if (source.sample) {
        if (items.length != 5) throw StateError('Sample files are missing');
        for (final name in ['Read me.txt', 'Sunset.pdf']) {
          final bytes = await chunk(engine, source, name, 0, 8);
          if (!String.fromCharCodes(bytes)
              .startsWith(name.endsWith('pdf') ? '%PDF' : 'Welcome')) {
            throw StateError('Unreadable sample $name');
          }
        }
        final output = File('${local!.path}/sample.txt');
        await checkTransfer(
          engine,
          await engine.transfer(source, 'Read me.txt', null, output.path),
        );
        if (!output.readAsStringSync().startsWith('Welcome')) {
          throw StateError('Sample download failed');
        }
        stdout.writeln('Offline text, PDF and sample download passed');
      }
      for (final name
          in source.sample
              ? ['Sunset.jpg', 'Arpeggio.m4a', 'Color bars.mp4']
              : ['photo.png', 'clip.wav', 'clip.mp4']) {
        final item = items.firstWhere((e) => e['Name'] == name);
        runApp(
          MaterialApp(
            home: Scaffold(
              body: Preview(
                key: ValueKey(name),
                engine: engine,
                drive: source,
                rows: items,
                initial: item,
                onChanged: (_) {},
                onDownload: (_) {},
              ),
            ),
          ),
        );
        if (name.endsWith('.png') || name.endsWith('.jpg')) {
          final image = await waitFor<Image>();
          final frame = Completer<void>();
          final stream = image.image.resolve(ImageConfiguration.empty);
          final listener = ImageStreamListener((info, _) {
            frame.complete();
            info.dispose();
          }, onError: (error, stack) => frame.completeError(error));
          stream.addListener(listener);
          await frame.future.timeout(const Duration(seconds: 10));
          stream.removeListener(listener);
          stdout.writeln('$name decoded');
          continue;
        }
        late final Player player;
        if (name.endsWith('wav') || name.endsWith('m4a')) {
          player = (await waitFor<AudioControls>()).player;
        } else {
          final video = await waitFor<Video>();
          await video.controller.waitUntilFirstFrameRendered.timeout(
            const Duration(seconds: 12),
          );
          player = video.controller.player;
        }
        const limit = Duration(seconds: 10);
        if (player.state.position.inMilliseconds < 200) {
          await player.stream.position
              .firstWhere((pos) => pos.inMilliseconds >= 200)
              .timeout(limit);
        }
        await player.pause();
        await player.seek(const Duration(seconds: 8));
        await player.play();
        await player.stream.position
            .firstWhere((pos) => pos.inSeconds >= 8)
            .timeout(limit);
        stdout.writeln('$name playback, pause, seek and resume passed');
        runApp(const SizedBox());
        await WidgetsBinding.instance.endOfFrame;
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
    }
    success = !renderError;
  } catch (e, trace) {
    stderr.writeln(trace);
    stderr.writeln('Native preview check failed: $e');
  } finally {
    if (engine.alive) await engine.close();
    await local?.delete(recursive: true);
    exit(success ? 0 : 1);
  }
}

Future<void> checkTransfer(Engine engine, int job) async {
  for (var i = 0; i < 150; i++) {
    final status = await engine.call('job/status', {'jobid': job});
    if (status['finished'] == true) {
      if (status['success'] != true) {
        throw StateError('Fixture transfer failed');
      }
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw TimeoutException('Fixture transfer stalled');
}

Future<void> checkQueue(Transfers queue, TransferRequest request) async {
  queue.enqueue([request]);
  final job = queue.jobs.first;
  for (var i = 0; i < 150; i++) {
    await queue.tick();
    if (!queue.active(job)) {
      if (job['state'] != 'Complete' || job.containsKey('stage')) {
        throw StateError('Store queue failed: ${job["detail"]}');
      }
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw TimeoutException('Sandbox queue stalled');
}
