// Opt-in Store captures. All drives and file contents are local fixtures.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Provider;
import 'package:flutter_test/flutter_test.dart';
import 'package:r2drive/edition.dart';
import 'package:r2drive/main.dart';
import 'package:r2drive/theme.dart';
import 'package:r2drive_core/r2drive_core.dart';

import 'browser_test.dart' show MemoryVault;
import 'workspace_test.dart' show SampleEngine, boundary, loadFonts, output;

class GalleryEngine extends SampleEngine {
  final List<int> art;
  GalleryEngine(this.art);
  @override
  Future<Json> call(String method, [Json params = const {}]) async {
    if (method != 'operations/getfile') throw StateError(method);
    final start = params['offset'] as int;
    return {
      'result': base64Encode(
        art.sublist(start, start + (params['count'] as int)),
      ),
    };
  }

  @override
  Future<List<Json>> list(
    Connection c,
    String path, {
    bool recursive = false,
  }) async {
    await connect(c);
    return [
      for (final (i, name) in [
        'Artwork',
        'Field recordings',
        'Final edits',
        'Location photos',
        'Alpine light.mp4',
        'Blue hour.wav',
        'Contact sheet.pdf',
        'Field notes.txt',
        'Lake at sunset.jpg',
        'Mountain pass.mov',
        'North shore.flac',
        'Pine forest.png',
        'Print proofs.zip',
        'Release notes.md',
        'Trail map.pdf',
        'Winter light.mp4',
      ].indexed)
        {
          'Name': name,
          'Path': name,
          'IsDir': i < 4,
          'Size': name.endsWith('.jpg')
              ? art.length
              : [
                  0,
                  0,
                  0,
                  0,
                  288475138,
                  43856902,
                  8346821,
                  5730,
                  0,
                  174284298,
                  7284119,
                  14153562,
                  86211561,
                  2819,
                  2834119,
                  423772613,
                ][i],
          'ModTime': DateTime.utc(2026, 10, 24 - i, 18).toIso8601String(),
        },
    ];
  }
}

class GalleryVault extends MemoryVault {
  @override
  List<Json> loadJobs() => [
    for (final name in ['Alpine light.mp4', 'Blue hour.wav', 'Trail map.pdf'])
      {'source': name, 'state': 'Complete'},
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  final art = File('$output/../art/Sunset.jpg').readAsBytesSync();
  for (final (style, mode) in [
    (Style.shad, Brightness.light),
    (Style.shad, Brightness.dark),
    (Style.comic, Brightness.light),
    (Style.retro, Brightness.light),
  ]) {
    testWidgets('Store gallery $style $mode', (t) async {
      expect(macStore, isTrue);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1180, 690);
      final vault = GalleryVault();
      final engine = GalleryEngine(art);
      final drives = [
        for (final (i, p) in [Provider.r2, Provider.aws, Provider.sftp].indexed)
          Connection(
            id: newId(),
            provider: p,
            name: ['Field studio', 'Film archive', 'Sound library'][i],
            host: ['a' * 32, '', 'studio.example.org'][i],
            bucket: ['north-coast', 'originals', '/audio'][i],
            access: 'demo',
            secret: 'demo',
            hostKey: p == Provider.sftp ? 'ssh-ed25519 ZGVtbw==' : '',
          ),
      ];
      vault.save('connections', [for (final c in drives) c.json]);
      vault.save('bookmarks', [
        for (final name in ['Artwork', 'Final edits', 'Location photos'])
          '${drives.first.id}/$name',
      ]);
      vault.save('settings', {
        'style': style.name,
        'mode': mode.name,
        'disconnected': [drives.last.id],
      });
      await t.pumpWidget(
        ProviderScope(
          child: RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: style.theme(mode),
              home: Home(services: (vault, engine)),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.runAsync(
        () => precacheImage(
          const AssetImage('assets/drive.png'),
          t.element(find.byType(Home)),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Mount'), findsNothing);
      Future<void> snap(String name) async {
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await t.runAsync(() async {
          final node =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final shot = await node.toImage(pixelRatio: 2);
          final data = await shot.toByteData(format: ui.ImageByteFormat.png);
          await File('$output/$name.png')
              .writeAsBytes(data!.buffer.asUint8List());
          shot.dispose();
        });
      }

      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.tap(f);
        await t.pumpAndSettle();
      }

      if (style == Style.comic || style == Style.retro) {
        await tap(find.byTooltip('Switch view'));
        await snap(style.name);
        await tap(find.text('Appearance'));
        await snap('${style.name}-style');
        return;
      }
      if (mode == Brightness.dark) {
        await tap(find.text('Lake at sunset.jpg'));
        final preview = find.byType(InteractiveViewer);
        expect(preview, findsOneWidget);
        final img = find.descendant(of: preview, matching: find.byType(Image));
        await t.runAsync(
          () => precacheImage(t.widget<Image>(img).image, t.element(img)),
        );
        await t.pumpAndSettle();
        await snap('preview');
        await tap(find.byTooltip('Close preview'));
        await tap(find.text('Transfers'));
        await snap('transfers');
        return;
      }
      await snap('browser');
      await t.enterText(find.byType(TextField), 'light');
      await snap('search');
      await tap(find.byTooltip('Clear filter'));
      await tap(find.byTooltip('Switch view'));
      await snap('grid');
      await tap(find.byTooltip('Share connection'));
      await snap('share');
      await tap(find.text('Export key'));
      await snap('encrypt');
      await tap(find.text('Cancel'));
      await tap(find.byTooltip('Add storage'));
      await snap('providers');
      await tap(find.text('Cloudflare R2').last);
      await snap('connection');
    });
  }
}
