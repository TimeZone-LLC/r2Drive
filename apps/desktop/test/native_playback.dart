// Standalone macOS target used by tooling/check-playback.sh. Never opens a vault.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:r2drive/engine.dart';
import 'package:r2drive/preview.dart';
import 'package:r2drive_core/r2drive_core.dart';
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
  final path = Platform.environment['R2DRIVE_FIXTURES']!;
  final engine = Engine(Directory(path), profileConfig: '$path/profile.conf');
  final drive = Connection(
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
    final items = await engine.list(drive, '');
    for (final name in ['photo.png', 'clip.wav', 'clip.mp4']) {
      final item = items.firstWhere((e) => e['Name'] == name);
      runApp(
        MaterialApp(
          home: Scaffold(
            body: Preview(
              key: ValueKey(name),
              engine: engine,
              drive: drive,
              rows: items,
              initial: item,
              onChanged: (_) {},
              onDownload: (_) {},
            ),
          ),
        ),
      );
      if (name.endsWith('.png')) {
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
        stdout.writeln('PNG decoded from linked drive');
        continue;
      }
      late final Player player;
      if (name.endsWith('wav')) {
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
    success = !renderError;
  } catch (e, trace) {
    stderr.writeln(trace);
    stderr.writeln('Native preview check failed: $e');
  } finally {
    await engine.close();
    exit(success ? 0 : 1);
  }
}
