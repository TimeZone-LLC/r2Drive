import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Provider;
import 'package:flutter_test/flutter_test.dart';
import 'package:r2drive/edition.dart';
import 'package:r2drive/main.dart';
import 'package:r2drive/theme.dart';
import 'package:r2drive_core/r2drive_core.dart';

import 'browser_test.dart' show MemoryVault;
import 'workspace_test.dart' show SampleEngine;

class DropVault extends MemoryVault {
  final jobs = <Json>[];
  @override
  void updateJobs(
    Iterable<Json> changes, {
    Iterable<Json> remove = const [],
    bool migrate = false,
  }) {
    jobs.addAll(changes);
  }
}

Future<void> nativeEvent(WidgetTester t, String method, Object data) async {
  const codec = StandardMethodCodec();
  await t.binding.defaultBinaryMessenger.handlePlatformMessage(
    'desktop_drop',
    codec.encodeMethodCall(MethodCall(method, data)),
    (_) {},
  );
}

void main() {
  late DropVault vault;
  late SampleEngine engine;
  late Connection drive;
  Future<void> start(
    WidgetTester t, {
    bool readOnly = false,
    bool mounted = false,
    double width = 1120,
  }) async {
    vault = DropVault();
    engine = SampleEngine();
    drive = Connection(
      id: newId(),
      provider: Provider.r2,
      name: 'Studio',
      host: 'a' * 32,
      access: 'test',
      secret: 'test',
      bucket: 'studio',
      readOnly: readOnly,
    );
    vault.save('connections', [drive.json]);
    if (mounted) engine.mounts[drive.id] = Directory.systemTemp.path;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 740);
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: Style.shad.theme(Brightness.dark),
          home: Home(services: (vault, engine)),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  for (final grid in [false, true]) {
    testWidgets('Native file and directory drop on a folder once, grid=$grid', (
      t,
    ) async {
      final base = Directory.systemTemp.createTempSync('r2drop');
      addTearDown(() => base.deleteSync(recursive: true));
      final files = [
        (File('${base.path}/notes.txt')..writeAsStringSync('fixture')).path,
        (Directory('${base.path}/nested')..createSync()).path,
      ];
      await start(t, width: grid ? 390 : 1120);
      if (grid) {
        await t.tap(find.byTooltip('Switch view'));
        await t.pumpAndSettle();
      }
      final pos = t.getCenter(find.text('Archives'));
      await nativeEvent(t, 'entered', [pos.dx, pos.dy]);
      await t.pump();
      expect(find.text('Upload to Studio / Archives'), findsOneWidget);
      await t.runAsync(() async {
        if (grid) {
          await nativeEvent(t, 'performOperation_macos', [
            {'path': files.first, 'isDirectory': false},
            {'path': files.last, 'isDirectory': true},
          ]);
        } else {
          await nativeEvent(t, 'performOperation', files);
        }
        for (var i = 0; i < 100 && vault.jobs.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await t.pumpAndSettle();
      expect(vault.jobs.map((j) => j['target']), [
        'Archives/notes.txt',
        'Archives/nested',
      ]);
      expect(vault.jobs.last['directory'], isTrue);
      expect(vault.jobs.first['move'], isFalse);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('Drop behind modal or onto read-only storage cannot enqueue', (
    t,
  ) async {
    await start(t, readOnly: true);
    final pos = t.getCenter(find.text('Archives'));
    await nativeEvent(t, 'entered', [pos.dx, pos.dy]);
    await t.pump();
    expect(find.textContaining('Use Drive options'), findsOneWidget);
    await nativeEvent(t, 'performOperation', ['/unknown']);
    await t.pumpAndSettle();
    expect(vault.jobs, isEmpty);
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Drive options'));
    await t.pumpAndSettle();
    await t.tap(find.text('Enable writes'));
    await t.pumpAndSettle();
    expect(find.text('Allow changes to Studio?'), findsOneWidget);
    await nativeEvent(t, 'entered', [pos.dx, pos.dy]);
    await t.pump();
    expect(find.textContaining('Use Drive options'), findsNothing);
    await nativeEvent(t, 'performOperation', ['/unknown']);
    await t.tap(find.text('Enable writes'));
    await t.pumpAndSettle();
    expect(vault.read('connections').single['readOnly'], isFalse);
    expect(find.text('Upload'), findsOneWidget);
    expect(vault.jobs, isEmpty);
  });

  for (final move in [true, false]) {
    testWidgets('Internal drag chooses move=$move with a folder destination', (
      t,
    ) async {
      await start(t, mounted: !macStore);
      final startPosition = t.getCenter(find.text('Audio mix.wav'));
      final end = t.getCenter(find.text('Archives'));
      final g = await t.startGesture(
        startPosition,
        kind: PointerDeviceKind.mouse,
      );
      await g.moveBy(const Offset(34, 0));
      await t.pump();
      await g.moveTo(end);
      await t.pump();
      await g.up();
      await t.pumpAndSettle();
      expect(vault.jobs, isEmpty);
      await t.tap(find.text(move ? 'Move here' : 'Copy here'));
      await t.pumpAndSettle();
      expect(vault.jobs.single['target'], 'Archives/Audio mix.wav');
      expect(vault.jobs.single['move'], move);
      expect(t.takeException(), isNull);
    });
  }
}
