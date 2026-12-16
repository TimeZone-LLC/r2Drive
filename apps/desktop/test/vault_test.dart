import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:r2drive/vault.dart';
import 'package:r2drive/sync.dart';
import 'package:r2drive_core/r2drive_core.dart';

void main() {
  final c = Connection(
    id: newId(),
    provider: Provider.r2,
    name: 'Synthetic',
    host: 'a' * 32,
    bucket: 'test-bucket',
    access: 'example',
    secret: 'example-secret',
    readOnly: true,
  );
  test(
    'portable vault authenticates content and separates sync records',
    () async {
      const pass = 'a disposable vault phrase';
      final encrypted = await portable(pass, value: c.json);
      expect(encrypted, isNot(contains('example-secret')));
      final imported = Connection.from(
        jsonDecode(await portable(pass, encoded: encrypted)),
        imported: true,
      );
      expect(imported.readOnly, isTrue);
      expect(imported.secret, c.secret);
      expect(imported.id, isNot(c.id));
      await expectLater(
        portable('different phrase', encoded: encrypted),
        throwsFormatException,
      );
      await expectLater(
        portable(pass, encoded: encrypted, purpose: 'r2drive-sync-v1'),
        throwsFormatException,
      );
      final doc = jsonDecode(encrypted);
      final bytes = base64Decode(doc['data']);
      bytes.last ^= 1;
      doc['data'] = base64Encode(bytes);
      await expectLater(
        portable(pass, encoded: jsonEncode(doc)),
        throwsFormatException,
      );
    },
  );
  test('untrusted path and endpoint validation', () {
    for (final name in [
      '..',
      '../secret',
      'a/b',
      'a\\b',
      'con',
      'aux.txt',
      'name:',
      'a\nb',
    ]) {
      expect(() => component(name), throwsFormatException);
    }
    for (final host in [
      'http://example.org',
      'https://user@host',
      'https://example.org/dir',
    ]) {
      expect(
        () => Connection.from({...c.json, 'provider': 's3', 'host': host}),
        throwsFormatException,
      );
    }
  });
  test(
    'browser vault can be pulled, merged and read by another client',
    () async {
      final server = Platform.environment['R2DRIVE_TEST_SERVER']!;
      const pass = 'synthetic-key-12345';
      const pwd = 'fixture-user-password';
      final email = Platform.environment['R2DRIVE_TEST_EMAIL']!;
      final list = await syncVault(
        server,
        email,
        pwd,
        pass,
        [],
        publish: false,
      );
      expect(list.single.bucket, 'bucket');
      final linked = Connection.from({
        ...c.json,
        'id': newId(),
        'access': '',
        'secret': '',
        'localProfile': 'local-only',
      });
      await syncVault(server, email, pwd, pass, [c, linked], publish: true);
      expect(
        (await syncVault(server, email, pwd, pass, [], publish: false)).length,
        2,
      );
    },
    skip: !Platform.environment.containsKey('R2DRIVE_TEST_SERVER'),
  );
}
