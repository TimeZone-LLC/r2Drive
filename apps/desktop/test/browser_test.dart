import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Provider;
import 'package:flutter_test/flutter_test.dart';
import 'package:r2drive/main.dart';
import 'package:r2drive/theme.dart';
import 'package:r2drive/engine.dart';
import 'package:r2drive/edition.dart';
import 'package:r2drive/vault.dart';
import 'package:r2drive_core/r2drive_core.dart';

class MemoryVault extends Fake implements Vault {
  @override
  List<Json> loadJobs() => [];
  final values = <String, dynamic>{};
  @override
  dynamic read(String id) => values[id];
  @override
  void save(String id, Object data) {
    values[id] = data;
  }
}

class Fixture extends Engine {
  Fixture() : super(Directory.systemTemp);
  @override
  Future<List<Json>> list(
    Connection c,
    String path, {
    bool recursive = false,
  }) async => [
    {
      'Name': 'test.txt',
      'Path': 'test.txt',
      'IsDir': false,
      'Size': 10,
      'ModTime': '2026-01-01',
    },
  ];
}

class LargeFolder extends Fixture {
  @override
  Future<List<Json>> list(
    Connection c,
    String path, {
    bool recursive = false,
  }) async => List.generate(
    100000,
    (i) => {
      'Name': 'item-$i.txt',
      'Path': 'item-$i.txt',
      'IsDir': false,
      'Size': i,
      'ModTime': '2026-01-01',
    },
  );
}

void main() {
  test(
    'The built-in sample cannot be imported, exported or modified',
    () async {
      const sample = Connection.sample();
      final engine = Fixture();
      expect(sample.id, hasLength(24));
      expect(sample.shareable, isFalse);
      expect(() => sample.json, throwsStateError);
      expect(() => engine.writable(sample), throwsA(isA<EngineError>()));
      await expectLater(
        engine.link(sample, 'Read me.txt'),
        throwsA(isA<EngineError>()),
      );
      final data = Connection(
        id: newId(),
        provider: Provider.aws,
        name: 'Test',
        host: '',
        bucket: 'bucket',
        access: 'test',
        secret: 'test',
      ).json;
      expect(
        () => Connection.from({...data, 'provider': 'sample'}, imported: true),
        throwsFormatException,
      );
      expect(
        () => Connection.from({...data, 'id': sample.id}),
        throwsFormatException,
      );
    },
  );
  if (macStore) {
    testWidgets(
      'Offline sample supports reconnect without saving a connection',
      (tester) async {
        tester.view.physicalSize = const Size(1120, 740);
        tester.view.devicePixelRatio = 1;
        final vault = MemoryVault();
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: Style.shad.theme(Brightness.dark),
              home: Home(services: (vault, Fixture())),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open sample drive'));
        await tester.pumpAndSettle();
        expect(find.text('test.txt'), findsOneWidget);
        expect(find.byTooltip('Share connection'), findsNothing);
        await tester.tap(find.text('Disconnect'));
        await tester.pumpAndSettle();
        expect(find.text('Drive disconnected'), findsOneWidget);
        expect(vault.read('connections'), isEmpty);
        await tester.tap(find.text('Connect'));
        await tester.pumpAndSettle();
        expect(find.text('test.txt'), findsOneWidget);
        await tester.tap(find.byTooltip('Drive options'));
        await tester.pumpAndSettle();
        expect(find.text('Close sample drive'), findsOneWidget);
        expect(find.text('Share connection'), findsNothing);
        expect(vault.read('connections'), isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }
  if (macStore || Platform.isMacOS) {
    testWidgets('Privacy and support are accessible before adding a drive', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1120, 740);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: Style.shad.theme(Brightness.dark),
            home: Home(services: (MemoryVault(), Fixture())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      for (final label in ['Privacy policy', 'Support']) {
        await tester.ensureVisible(find.text(label));
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('Virtualized list filters 100,000 fixture entries', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1120, 740);
    tester.view.devicePixelRatio = 1;
    final vault = MemoryVault();
    vault.save('connections', [
      Connection(
        id: newId(),
        provider: Provider.aws,
        name: 'Large folder',
        host: '',
        bucket: 'bucket',
        access: 'test',
        secret: 'test',
      ).json,
    ]);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: Style.shad.theme(Brightness.dark),
          home: Home(services: (vault, LargeFolder())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('100000 items'), findsOneWidget);
    expect(find.text('item-99999.txt'), findsNothing);
    await tester.enterText(find.byType(TextField), 'item-99999');
    await tester.pumpAndSettle();
    expect(find.text('item-99999.txt'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  for (final look in Style.values) {
    testWidgets('Browse and select in ${look.name}', (tester) async {
      tester.view.physicalSize = const Size(880, 580);
      tester.view.devicePixelRatio = 1;
      final vault = MemoryVault();
      vault.save('settings', {'style': look.name});
      vault.save('connections', [
        Connection(
          id: newId(),
          provider: Provider.aws,
          name: 'Test',
          host: '',
          bucket: 'bucket',
          access: 'example',
          secret: 'example-secret',
        ).json,
      ]);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: look.theme(Brightness.light),
            home: Home(services: (vault, Fixture())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('test.txt'), findsOneWidget);
      await tester.tap(find.text('test.txt'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.textContaining('1 selected'), findsOneWidget);
      await tester.tap(find.byTooltip('Close preview'));
      await tester.pumpAndSettle();
      if (macStore) {
        expect(find.text('Mount'), findsNothing);
        expect(vaultLabel, 'art.arcane.r2drive.v1');
        await tester.tap(find.byTooltip('Drive options'));
        await tester.pumpAndSettle();
        expect(find.text('Mount'), findsNothing);
        expect(find.text('Disconnect'), findsWidgets);
        return;
      }
      await tester.tap(find.text('Mount'));
      await tester.pumpAndSettle();
      expect(find.text('Mount Test'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
