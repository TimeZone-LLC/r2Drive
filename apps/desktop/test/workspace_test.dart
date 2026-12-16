import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Provider;
import 'package:flutter_test/flutter_test.dart';
import 'package:r2drive/main.dart';
import 'package:r2drive/theme.dart';
import 'package:r2drive/engine.dart';
import 'package:r2drive_core/r2drive_core.dart';

import 'browser_test.dart' show Fixture, MemoryVault;

class SampleEngine extends Fixture {
  bool fail = false, block = false;
  int requests = 0;
  @override
  Future<void> connect(Connection c) async {
    if (fail) throw EngineError('Check the connection.');
    configured.add(c.id);
  }

  @override
  Future<void> forget(Connection c) async => configured.remove(c.id);
  @override
  Future<void> eject(Connection c) async {
    if (block) throw EngineError('Wait for pending uploads.');
    mounts.remove(c.id);
  }

  @override
  Future<List<Json>> list(
    Connection c,
    String path, {
    bool recursive = false,
  }) async {
    requests++;
    await connect(c);
    return [
      for (final (i, name) in [
        'Archives',
        'Brand assets',
        'Exports',
        'Photography',
        'Audio mix.wav',
        'Cover.png',
        'Design notes.pdf',
        'Manifest.json',
        'Originals.zip',
        'Showreel.mp4',
        'Storyboard.psd',
        'Two very long words and a filename that is large enough to reach the end of this window.txt',
      ].indexed)
        {
          'Name': name,
          'Path': name,
          'IsDir': i < 4,
          'Size': 41222 * (i + 4) * i,
          'ModTime': '2026-08-${21 - i}T15:42:00Z',
        },
    ];
  }
}

final output = Platform.environment['R2DRIVE_GALLERY'];
final boundary = GlobalKey();
Future<void> capture(WidgetTester t, String name) async {
  if (output == null) return;
  await t.runAsync(() async {
    final view =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await view.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$output/$name.png').writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> loadFonts() async {
  if (output == null) return;
  final assets =
      '${Platform.environment["FLUTTER_ROOT"]}/bin/cache/artifacts/material_fonts';
  for (final pair in {
    'Ahem': '$assets/Roboto-Regular.ttf',
    'Roboto': '$assets/Roboto-Regular.ttf',
    'Tahoma': '$assets/Roboto-Regular.ttf',
    'Comic Neue': 'assets/ComicNeue-Regular.ttf',
    'Bangers': 'assets/Bangers-Regular.ttf',
    'MaterialIcons': '$assets/MaterialIcons-Regular.otf',
  }.entries) {
    await (FontLoader(pair.key)..addFont(
          File(pair.value).readAsBytes().then((it) => ByteData.sublistView(it)),
        ))
        .load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  for (final style in Style.values) {
    for (final bright in Brightness.values) {
      testWidgets('${style.name} ${bright.name} drive lifecycle and layout', (
        t,
      ) async {
        final name = '${style.name}-${bright.name}';
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(1120, 740);
        final engine = SampleEngine(), vault = MemoryVault();
        final c = Connection(
          id: newId(),
          provider: Provider.r2,
          name: 'Cloudflare R2',
          host: 'a' * 32,
          bucket: 'studio-media',
          access: '',
          secret: '',
          localProfile: 'example',
          readOnly: true,
        );
        vault.save('settings', {'style': style.name, 'mode': bright.name});
        vault.save('connections', [
          c.json,
          Connection(
            id: newId(),
            provider: Provider.aws,
            name: 'Backup vault',
            host: '',
            bucket: 'studio-backup',
            access: 'test',
            secret: 'sample',
          ).json,
        ]);
        vault.save('bookmarks', [
          '${c.id}/Brand assets',
          '${c.id}/Photography',
        ]);
        Future<void> render() async {
          await t.pumpWidget(const SizedBox());
          engine.disconnected.clear();
          await t.pumpWidget(
            ProviderScope(
              key: UniqueKey(),
              child: RepaintBoundary(
                key: boundary,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: style.theme(bright),
                  home: Home(services: (vault, engine)),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
        }

        Future<void> tap(Finder f) async {
          await t.tap(f);
          await t.pumpAndSettle();
        }

        await render();
        expect(find.text('Archives'), findsOneWidget);
        expect(find.text('Upload'), findsNothing);
        expect(find.byTooltip('Share connection'), findsNothing);
        if (output != null) {
          await t.runAsync(
            () => precacheImage(
              const AssetImage('assets/drive.png'),
              t.element(find.byType(Home)),
            ),
          );
          await t.pumpAndSettle();
        }
        await capture(t, name);
        await tap(find.byTooltip('Switch view'));
        await capture(t, '$name-grid');
        await tap(find.text('Cover.png'));
        expect(find.byTooltip('Close preview'), findsOneWidget);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
        expect(find.byTooltip('Close preview'), findsNothing);
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tap(find.text('Audio mix.wav'));
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        expect(find.byTooltip('Close preview'), findsNothing);
        expect(find.textContaining('2 selected'), findsOneWidget);
        await tap(find.byTooltip('Clear selection'));
        await tap(find.byTooltip('Switch view'));
        await tap(find.text('Appearance'));
        await capture(t, '$name-appearance');
        await tap(find.text('Done'));
        t.view.physicalSize = const Size(880, 580);
        await t.pumpAndSettle();
        await tap(find.text('Cover.png'));
        expect(find.byTooltip('Close preview'), findsOneWidget);
        await tap(find.byTooltip('Close preview'));
        await capture(t, '$name-compact');
        await tap(find.text('Disconnect'));
        expect(find.text('Drive disconnected'), findsOneWidget);
        expect(find.text('Cover.png'), findsNothing);
        expect(vault.read('connections'), hasLength(2));
        await capture(t, '$name-offline');
        final count = engine.requests;
        await render();
        expect(engine.requests, count);
        expect(find.text('Drive disconnected'), findsOneWidget);
        await tap(find.byTooltip('Drive options').first);
        await tap(find.text('Connect').last);
        expect(engine.requests, count + 1);
        expect(find.text('Archives'), findsOneWidget);
        engine.mounts[c.id] = '/mock';
        engine.block = true;
        await tap(find.text('Disconnect'));
        expect(engine.mounts, contains(c.id));
        expect(find.text('Wait for pending uploads.'), findsOneWidget);
        engine.block = false;
        await tap(find.text('Disconnect'));
        expect(engine.mounts, isEmpty);
        engine.fail = true;
        await tap(find.text('Connect'));
        expect(find.text('Drive disconnected'), findsOneWidget);
        engine.fail = false;
        await tap(find.text('Backup vault'));
        await tap(find.text('Archives'));
        await tap(find.text('Transfers'));
        await capture(t, '$name-transfers');
        expect(t.takeException(), isNull);
        vault.save('connections', []);
        vault.save('bookmarks', []);
        await render();
        expect(find.text('Add your first drive'), findsOneWidget);
        await capture(t, '$name-first');
      });
    }
  }
}
