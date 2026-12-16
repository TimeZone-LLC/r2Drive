import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:r2drive_core/r2drive_core.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:sqlite3/sqlite3.dart';

import 'edition.dart';

String seal(SodiumSumo sodium, SecureKey key, Object value, String purpose) {
  final nonce = sodium.randombytes.buf(24);
  final text = sodium.crypto.aeadXChaCha20Poly1305IETF.encrypt(
    message: utf8.encode(jsonEncode(value)),
    nonce: nonce,
    key: key,
    additionalData: utf8.encode(purpose),
  );
  return base64Encode([...nonce, ...text]);
}

dynamic unseal(
  SodiumSumo sodium,
  SecureKey key,
  String encoded,
  String purpose,
) {
  final data = base64Decode(encoded);
  final plain = sodium.crypto.aeadXChaCha20Poly1305IETF.decrypt(
    cipherText: data.sublist(24),
    nonce: data.sublist(0, 24),
    key: key,
    additionalData: utf8.encode(purpose),
  );
  return jsonDecode(utf8.decode(plain));
}

Future<String> portable(
  String password, {
  Json? value,
  String? encoded,
  String purpose = 'r2drive-share-v1',
}) => Isolate.run(() async {
  final sodium = await SodiumSumoInit.init();
  if (password.length < 12) {
    throw const FormatException('Use a passphrase of at least 12 characters.');
  }
  try {
    final doc = encoded == null ? null : jsonDecode(encoded);
    if (doc != null && doc['format'] != purpose) throw const FormatException();
    final salt = doc == null
        ? sodium.randombytes.buf(16)
        : base64Decode(doc['salt']);
    final key = sodium.crypto.pwhash.callStr(
      outLen: 32,
      password: password,
      salt: salt,
      opsLimit: 3,
      memLimit: 67108864,
      alg: CryptoPwhashAlgorithm.argon2id13,
    );
    try {
      if (doc != null) {
        return jsonEncode(unseal(sodium, key, doc['data'], purpose));
      }
      return jsonEncode({
        'format': purpose,
        'salt': base64Encode(salt),
        'data': seal(sodium, key, value!, purpose),
      });
    } finally {
      key.dispose();
    }
  } catch (_) {
    throw const FormatException(
      'Invalid encrypted document or incorrect passphrase.',
    );
  }
});

class Vault {
  final Database db;
  final SodiumSumo sodium;
  final SecureKey key;
  Vault._(this.db, this.sodium, this.key);
  static Vault memory(SodiumSumo sodium) {
    final db = sqlite3.openInMemory();
    db.execute('CREATE TABLE vault (id TEXT PRIMARY KEY, data TEXT NOT NULL)');
    return Vault._(db, sodium, sodium.secureRandom(32));
  }

  static Future<Vault> open(Directory dir) async {
    const storage = FlutterSecureStorage(
      mOptions: MacOsOptions(usesDataProtectionKeychain: false),
    );
    final sodium = await SodiumSumoInit.init();
    final db = sqlite3.open(p.join(dir.path, 'vault.sqlite'));
    db.execute(
      'CREATE TABLE IF NOT EXISTS vault (id TEXT PRIMARY KEY, data TEXT NOT NULL)',
    );
    const label = vaultLabel;
    var raw = await storage.read(key: label);
    if (raw == null) {
      if (db.select('SELECT id FROM vault LIMIT 1').isNotEmpty) {
        throw StateError('The vault key is missing from secure storage.');
      }
      raw = base64Encode(sodium.randombytes.buf(32));
      await storage.write(key: label, value: raw);
    }
    return Vault._(db, sodium, sodium.secureCopy(base64Decode(raw)));
  }

  void save(String id, Object data) => db.execute(
    'INSERT OR REPLACE INTO vault VALUES (?,?)',
    [id, seal(sodium, key, data, 'r2drive-local-v1/$id')],
  );
  dynamic read(String id) {
    final items = db.select('SELECT data FROM vault WHERE id=?', [id]);
    return items.isEmpty
        ? null
        : unseal(sodium, key, items.first['data'], 'r2drive-local-v1/$id');
  }

  List<Json> loadJobs() {
    final legacy = read('jobs');
    if (legacy != null) {
      final jobs = (legacy as List).cast<Json>();
      for (final j in jobs) {
        j['id'] = newId();
      }
      updateJobs(jobs.reversed, migrate: true);
    }
    return db
        .select(
          "SELECT id,data FROM vault WHERE id GLOB 'job/*' ORDER BY rowid DESC",
        )
        .map(
          (row) =>
              unseal(sodium, key, row['data'], 'r2drive-local-v1/${row["id"]}')
                  as Json,
        )
        .toList();
  }

  void updateJobs(
    Iterable<Json> changes, {
    Iterable<Json> remove = const [],
    bool migrate = false,
  }) {
    db.execute('BEGIN IMMEDIATE');
    try {
      for (final job in changes) {
        final id = 'job/${job["id"]}';
        db.execute(
          'INSERT INTO vault VALUES (?,?) ON CONFLICT(id) DO UPDATE SET data=excluded.data',
          [id, seal(sodium, key, job, 'r2drive-local-v1/$id')],
        );
      }
      for (final j in remove) {
        this.remove('job/${j["id"]}');
      }
      if (migrate) this.remove('jobs');
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  void remove(String id) => db.execute('DELETE FROM vault WHERE id=?', [id]);

  void close() {
    key.dispose();
    db.close();
  }
}
