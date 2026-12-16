import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Provider;
import 'package:flutter_test/flutter_test.dart';
import 'package:r2drive/dialogs.dart';
import 'package:r2drive/edition.dart';
import 'package:r2drive/main.dart';
import 'package:r2drive/theme.dart';
import 'package:r2drive_core/r2drive_core.dart';

import 'browser_test.dart' show MemoryVault;
import 'workspace_test.dart' show SampleEngine, capture, boundary, loadFonts;

const sizes = [
  Size(320, 290),
  Size(320, 568),
  Size(375, 812),
  Size(412, 915),
  Size(480, 320),
  Size(579, 410),
  Size(580, 410),
  Size(600, 360),
  Size(768, 1024),
  Size(879, 580),
  Size(880, 580),
  Size(980, 560),
  Size(1000, 430),
  Size(1120, 740),
  Size(1499, 940),
  Size(1500, 940),
  Size(1920, 1080),
  Size(2560, 1080),
  Size(3440, 1440),
];

class TransferVault extends MemoryVault {
  @override
  List<Json> loadJobs() => [
    {
      'source': 'Production masters and additional footage.mp4',
      'state': 'Complete',
    },
    {
      'source': 'Cover.png',
      'state': 'Failed',
      'detail': 'Destination already exists.',
    },
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  testWidgets('Drive letter picker fits the narrow Windows mount dialog', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = sizes.first;
    for (final style in Style.values) {
      for (final letters in [
        <String>[],
        ['R:', 'S:'],
      ]) {
        await t.pumpWidget(
          MaterialApp(
            theme: style.theme(Brightness.light),
            home: Scaffold(
              body: AlertDialog(
                scrollable: true,
                content: SizedBox(
                  width: 430,
                  child: DriveLetterPicker(
                    key: ValueKey(letters.length),
                    available: letters,
                    letter: letters.firstOrNull,
                    onChanged: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(
          find.text(letters.firstOrNull ?? 'No free drive letters'),
          findsOneWidget,
        );
      }
    }
  });
  for (final style in Style.values) {
    testWidgets('Adaptive workspace in ${style.name}', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = sizes.first;
      final vault = TransferVault(), engine = SampleEngine();
      final drive = Connection(
        id: newId(),
        provider: Provider.aws,
        name: 'Photography archive and production masters',
        bucket: 'sample',
        host: '',
        access: 'test',
        secret: 'test',
      );
      vault.save('connections', [drive.json]);
      vault.save('settings', {'style': style.name});
      await t.pumpWidget(
        ProviderScope(
          child: RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: style.theme(Brightness.light),
              home: Home(services: (vault, engine)),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
        expect(
          t.takeException(),
          isNull,
          reason: '$f at ${t.view.physicalSize}',
        );
      }

      Future<void> tool(String name) => tap(find.byTooltip(name));
      Future<void> size(Size size) async {
        t.view.physicalSize = size;
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '$size');
      }

      Future<void> sweep(String phase) async {
        for (final value in sizes) {
          await size(value);
          if (macStore) {
            expect(find.byTooltip('Mount'), findsNothing);
            expect(find.text('Mount'), findsNothing);
          }
          if ([375, 600, 768, 1500, 3440].contains(value.width)) {
            await capture(t, '${style.name}-$phase-${value.width.toInt()}');
          }
        }
        await size(sizes.first);
      }

      await sweep('list');
      await tool('Switch view');
      await sweep('grid');
      await tool('Switch view');
      await tap(find.text('Archives'));
      await tool('Parent');
      await tool('Search');
      await t.enterText(find.byType(TextField), 'cover');
      await t.pumpAndSettle();
      await tap(find.text('Cover.png'));
      await sweep('preview');
      await tool('Close preview');
      await tool('Close search');
      await tap(find.byTooltip('Select').first);
      await sweep('selection');
      await tool('Clear selection');
      if (!macStore) {
        await tool('Mount');
        await tap(find.text('Cancel'));
        engine.mounts[drive.id] = '/mock';
        await tool('File actions');
        await tap(find.text('Refresh'));
        await sweep('mounted');
      }
      await tool('Disconnect');
      await sweep('offline');
      await tap(find.text('Connect'));
      await tool('Drives');
      await tap(find.text('Transfers'));
      expect(find.byTooltip('Retry'), findsOneWidget);
      await sweep('transfers');
      await tool('Pause queue');
      await tool('Hide transfers');
      await tool('Drives');
      await tap(find.text('Appearance'));
      await size(const Size(375, 812));
      await capture(t, '${style.name}-appearance');
      await tap(find.text('Done'));
      await size(sizes.first);
      await tap(find.text('Encrypted sync'));
      await tap(find.text('Cancel'));
      await tap(find.byTooltip('Add storage'));
      await tap(find.text('Cloudflare R2'));
      await tap(find.text('Cancel'));
      await tap(find.text(drive.name).last);
      expect(find.text('Archives'), findsOneWidget);
    });
  }
}
