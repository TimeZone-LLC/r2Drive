import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:r2drive_core/r2drive_core.dart';

import 'engine.dart';
import 'media_source.dart';
import 'theme.dart';

Future<Uint8List> chunk(
  Engine engine,
  Connection drive,
  String path,
  int offset,
  int count,
) async {
  final r = await engine.call('operations/getfile', {
    'fs': await engine.workspaceFs(drive),
    'remote': relative(path),
    'offset': offset,
    'count': count,
    'base64': true,
  });
  return base64Decode(r['result']);
}

class Preview extends StatefulWidget {
  final Engine engine;
  final Connection drive;
  final List<Json> rows;
  final Json initial;
  final ValueChanged<Json> onChanged;
  final ValueChanged<Json> onDownload;
  const Preview({
    required this.engine,
    required this.drive,
    required this.rows,
    required this.initial,
    required this.onChanged,
    required this.onDownload,
    super.key,
  });
  @override
  State<Preview> createState() => _PreviewState();
}

class _PreviewState extends State<Preview> {
  late Json item = widget.initial;
  late int index = widget.rows.indexOf(item);
  int? adjacent(int delta) {
    if (index < 0) return null;
    for (var i = index + delta; i >= 0 && i < widget.rows.length; i += delta) {
      final row = widget.rows[i];
      if (row['IsDir'] != true &&
          PreviewKind.of(row['Name']) != PreviewKind.other) {
        return i;
      }
    }
    return null;
  }

  void go(int i) {
    setState(() {
      index = i;
      item = widget.rows[i];
    });
    widget.onChanged(item);
  }

  @override
  Widget build(BuildContext context) {
    final before = adjacent(-1), after = adjacent(1);
    final String name = item['Name'], path = item['Path'];
    final int size = item['Size'];
    final kind = PreviewKind.of(name);
    final audio = kind == PreviewKind.audio;
    final screen = MediaQuery.sizeOf(context);
    final compact = screen.width < 680 || screen.height < 500;
    final ext = p.extension(name).toLowerCase();
    return CallbackShortcuts(
      bindings: {
        if (before != null)
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => go(before),
        if (after != null)
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => go(after),
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.pop(context),
      },
      child: Focus(
        autofocus: true,
        child: Dialog(
          clipBehavior: Clip.antiAlias,
          insetPadding: compact
              ? const EdgeInsets.all(6)
              : const EdgeInsets.symmetric(horizontal: 36, vertical: 32),
          child: SizedBox(
            width: audio ? 580 : min(1920, max(960, screen.width * .82)),
            height: audio ? 290 : max(660, screen.height * .85),
            child: Column(
              children: [
                Padding(
                  padding: compact
                      ? const EdgeInsets.fromLTRB(12, 6, 2, 6)
                      : const EdgeInsets.fromLTRB(20, 10, 10, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              [
                                if (ext.isNotEmpty)
                                  ext.substring(1).toUpperCase(),
                                bytes(size),
                              ].join('  ·  '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Previous file',
                        onPressed: before == null ? null : () => go(before),
                        icon: const Icon(Icons.chevron_left),
                      ),
                      IconButton(
                        tooltip: 'Next file',
                        onPressed: after == null ? null : () => go(after),
                        icon: const Icon(Icons.chevron_right),
                      ),
                      IconButton(
                        tooltip: 'Download this file',
                        onPressed: () => widget.onDownload(item),
                        icon: const Icon(Icons.download_outlined),
                      ),
                      IconButton(
                        tooltip: 'Close preview',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                Expanded(
                  child: PreviewContent(
                    key: ValueKey(path),
                    name: name,
                    size: size,
                    read: (start, count) =>
                        chunk(widget.engine, widget.drive, path, start, count),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PreviewContent extends StatefulWidget {
  final String name;
  final int size;
  final ReadPart read;
  const PreviewContent({
    required this.name,
    required this.size,
    required this.read,
    super.key,
  });
  @override
  State<PreviewContent> createState() => _PreviewContentState();
}

class _PreviewContentState extends State<PreviewContent> {
  late final Future<Widget> content = _load();
  MediaSource? source;
  Player? player;
  StreamSubscription<String>? errors;
  bool failed = false;

  Widget message(String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
  Widget get unsupported => message(
    'This file couldn’t be previewed. Download it to open in another app.',
  );

  Future<Widget> _load() async {
    final kind = PreviewKind.of(widget.name);
    final size = widget.size;
    if (size <= 0) return message('This file has no content to preview.');
    if (kind == PreviewKind.other) return unsupported;
    if (kind.playable) {
      final stream = await MediaSource.start(
        size,
        p.extension(widget.name).toLowerCase(),
        widget.read,
      );
      if (!mounted) {
        await stream.close();
        return const SizedBox();
      }
      source = stream;
      final instance = player = Player();
      errors = instance.stream.error.listen((_) {
        if (mounted && !failed) setState(() => failed = true);
      });
      final controller = kind == PreviewKind.video
          ? VideoController(instance)
          : null;
      await instance.open(Media(stream.uri.toString()));
      if (!mounted) return const SizedBox();
      return controller == null
          ? AudioControls(player: instance)
          : LayoutBuilder(
              builder: (context, box) {
                final controls = MaterialDesktopVideoControlsThemeData(
                  bottomButtonBarMargin: const EdgeInsets.symmetric(
                    horizontal: 8,
                  ),
                  bottomButtonBar: [
                    const MaterialDesktopPlayOrPauseButton(),
                    const MaterialDesktopVolumeButton(sliderWidth: 72),
                    if (box.maxWidth >= 480)
                      const MaterialDesktopPositionIndicator(),
                    const Spacer(),
                    const MaterialDesktopFullscreenButton(),
                  ],
                );
                return MaterialDesktopVideoControlsTheme(
                  normal: controls,
                  fullscreen: controls,
                  child: Video(controller: controller, fit: BoxFit.contain),
                );
              },
            );
    }
    final binary = kind != PreviewKind.text;
    if (binary && size > 32 * 1024 * 1024) {
      return message(
        'Download images and PDFs over 32 MiB to open them locally.',
      );
    }
    final limit = binary ? size : min(size, 256 * 1024);
    final data = BytesBuilder(copy: false);
    while (data.length < limit) {
      final block = await widget.read(
        data.length,
        min(1024 * 1024, limit - data.length),
      );
      if (!mounted) return const SizedBox();
      if (block.isEmpty) throw const FormatException();
      data.add(block);
    }
    final buffer = data.takeBytes();
    if (kind == PreviewKind.image) {
      return InteractiveViewer(
        maxScale: 8,
        child: Center(
          child: Image.memory(
            buffer,
            cacheWidth: 2000,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => unsupported,
          ),
        ),
      );
    }
    if (kind == PreviewKind.pdf) {
      return PdfViewer.data(buffer, sourceName: widget.name);
    }
    return Align(
      alignment: Alignment.topLeft,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(22),
        child: SelectableText(
          '${utf8.decode(buffer, allowMalformed: true)}${size > limit ? '\n\n… Preview limited to 256 KiB.' : ''}',
          style: const TextStyle(fontFamily: 'monospace', height: 1.5),
        ),
      ),
    );
  }

  @override
  void dispose() {
    errors?.cancel();
    source?.close();
    player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Widget>(
    future: content,
    builder: (_, snapshot) {
      if (failed || snapshot.hasError) return unsupported;
      return snapshot.data ?? const Center(child: CircularProgressIndicator());
    },
  );
}

String clockTime(Duration duration) {
  String pad(int value) => value.toString().padLeft(2, '0');
  final hours = duration.inHours;
  return '${hours > 0 ? '$hours:' : ''}${pad(duration.inMinutes % 60)}:${pad(duration.inSeconds % 60)}';
}

class AudioControls extends StatefulWidget {
  final Player player;
  const AudioControls({required this.player, super.key});
  @override
  State<AudioControls> createState() => _AudioControlsState();
}

class _AudioControlsState extends State<AudioControls> {
  Player get player => widget.player;
  double? seeking;
  late final List<StreamSubscription<dynamic>> subscriptions;
  @override
  void initState() {
    super.initState();
    subscriptions = [
      for (final stream in <Stream<dynamic>>[
        player.stream.position,
        player.stream.duration,
        player.stream.playing,
        player.stream.volume,
        player.stream.completed,
        player.stream.buffering,
      ])
        stream.listen((_) {
          if (mounted) setState(() {});
        }),
    ];
  }

  @override
  void dispose() {
    for (final sub in subscriptions) {
      sub.cancel();
    }
    super.dispose();
  }

  Future<void> toggle() async {
    if (player.state.completed) {
      await player.seek(Duration.zero);
      await player.play();
    } else {
      await player.playOrPause();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = player.state;
    final total = state.duration.inMilliseconds.toDouble();
    final elapsed =
        seeking ?? state.position.inMilliseconds.toDouble().clamp(0.0, total);
    final playing = state.playing && !state.completed;
    final theme = Theme.of(context);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.space): toggle},
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (_, box) {
            final narrow = box.maxWidth < 440;
            return Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: narrow ? 10 : 28,
                  vertical: 8,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (box.maxHeight >= 170)
                      if (state.buffering)
                        const SizedBox.square(
                          dimension: 42,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      else
                        Icon(
                          Icons.graphic_eq_rounded,
                          size: 42,
                          color: theme.colorScheme.primary,
                        ),
                    Row(
                      children: [
                        Text(
                          clockTime(Duration(milliseconds: elapsed.round())),
                        ),
                        Expanded(
                          child: Slider(
                            value: elapsed,
                            max: max(1, total),
                            onChanged: total <= 0
                                ? null
                                : (v) => setState(() => seeking = v),
                            onChangeEnd: (v) async {
                              await player.seek(
                                Duration(milliseconds: v.round()),
                              );
                              if (mounted) setState(() => seeking = null);
                            },
                          ),
                        ),
                        Text(clockTime(state.duration)),
                      ],
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'Back 10 seconds',
                          icon: const Icon(Icons.replay_10_rounded),
                          onPressed: () => player.seek(
                            Duration(
                              milliseconds: max(0, elapsed.toInt() - 10000),
                            ),
                          ),
                        ),
                        IconButton.filled(
                          tooltip: playing ? 'Pause' : 'Play',
                          iconSize: 31,
                          icon: Icon(
                            playing ? Icons.pause : Icons.play_arrow_rounded,
                          ),
                          onPressed: toggle,
                        ),
                        IconButton(
                          tooltip: 'Forward 10 seconds',
                          icon: const Icon(Icons.forward_10_rounded),
                          onPressed: () => player.seek(
                            Duration(
                              milliseconds: min(
                                total.toInt(),
                                elapsed.toInt() + 10000,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 18),
                        IconButton(
                          tooltip: state.volume == 0 ? 'Unmute' : 'Mute',
                          icon: Icon(
                            state.volume == 0
                                ? Icons.volume_off_outlined
                                : Icons.volume_up_outlined,
                          ),
                          onPressed: () =>
                              player.setVolume(state.volume == 0 ? 100 : 0),
                        ),
                        if (!narrow)
                          SizedBox(
                            width: 125,
                            child: Slider(
                              value: state.volume.clamp(0.0, 100.0),
                              max: 100,
                              onChanged: player.setVolume,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
