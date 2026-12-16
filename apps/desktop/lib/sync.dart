import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:r2drive_core/r2drive_core.dart';

import 'vault.dart';

Future<List<Connection>?> syncDialog(
  BuildContext context,
  Vault vault,
  List<Connection> drives,
) async {
  final host = TextEditingController(text: vault.read('server') ?? '');
  final email = TextEditingController(),
      password = TextEditingController(),
      phrase = TextEditingController();
  bool busy = false;
  String? error;
  return showDialog<List<Connection>>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (context, update) {
        Future<void> run(bool publish) async {
          update(() {
            busy = true;
            error = null;
          });
          try {
            final list = await syncVault(
              host.text,
              email.text,
              password.text,
              phrase.text,
              drives,
              publish: publish,
            );
            vault.save('server', host.text);
            if (ctx.mounted) Navigator.pop(ctx, list);
          } catch (e) {
            update(() {
              busy = false;
              error = e is FormatException
                  ? e.message
                  : 'Sync failed. Check the server and login, then retry.';
            });
          }
        }

        return AlertDialog(
          title: const Text('Encrypted sync'),
          content: SizedBox(
            width: 430,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Use an account created in the web companion. Merge uploads all R2 and S3 connections and imports missing drives. SFTP stays on this device.',
                  ),
                  for (final e in {
                    host: 'Server origin',
                    email: 'Email',
                    password: 'Account password',
                    phrase: 'Separate vault passphrase',
                  }.entries)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: TextField(
                        controller: e.key,
                        enabled: !busy,
                        obscureText: e.key == password || e.key == phrase,
                        decoration: InputDecoration(labelText: e.value),
                      ),
                    ),
                  if (error != null) Text(error!),
                  if (busy) const LinearProgressIndicator(),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            OutlinedButton(
              onPressed: busy ? null : () => run(false),
              child: const Text('Pull'),
            ),
            FilledButton(
              onPressed: busy ? null : () => run(true),
              child: const Text('Merge'),
            ),
          ],
        );
      },
    ),
  );
}

Future<List<Connection>> syncVault(
  String origin,
  String email,
  String password,
  String phrase,
  List<Connection> drives, {
  required bool publish,
}) async {
  const purpose = 'r2drive-sync-v1';
  final base = Uri.parse(origin.trim());
  if (base.host.isEmpty ||
      base.userInfo.isNotEmpty ||
      !(base.scheme == 'https' ||
          base.scheme == 'http' &&
              ['localhost', '127.0.0.1'].contains(base.host))) {
    throw const FormatException('Enter an HTTPS origin.');
  }
  if (phrase == password || phrase.length < 12) {
    throw const FormatException(
      'Choose a separate vault passphrase of at least 12 characters.',
    );
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  String? token;
  Future<Json> api(String path, [Json? body]) async {
    final req = await client.openUrl(
      body == null ? 'GET' : 'POST',
      base.resolve('/api/collections/$path'),
    );
    req.followRedirects = false;
    if (token != null) req.headers.set('Authorization', token);
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final res = await req.close().timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw const FormatException(
        'Check login or retry after a conflicting sync.',
      );
    }
    return jsonDecode(await utf8.decoder.bind(res).join());
  }

  try {
    final auth = await api('users/auth-with-password', {
      'identity': email,
      'password': password,
    });
    token = auth['token'];
    final data = await api('vaults/records?sort=-revision&perPage=1');
    final latest = (data['items'] as List).firstOrNull;
    final entries = <String, Connection>{};
    if (latest != null) {
      final content = jsonDecode(
        await portable(phrase, encoded: latest['payload'], purpose: purpose),
      );
      for (final d in content['connections']) {
        final c = Connection.from(d);
        if (c.ssh || c.linked) {
          throw const FormatException('Unexpected local profile.');
        }
        entries[c.id] = c;
      }
    }
    if (publish) {
      for (final c in drives.where((d) => !d.ssh && d.shareable)) {
        if (entries.containsKey(c.id) &&
            jsonEncode(entries[c.id]!.json) != jsonEncode(c.json)) {
          throw const FormatException(
            'Conflicting connection. Import as a new drive.',
          );
        }
        entries[c.id] = c;
      }
      final payload = await portable(
        phrase,
        purpose: purpose,
        value: {'connections': entries.values.map((c) => c.json).toList()},
      );
      await api('vaults/records', {
        'owner': auth['record']['id'],
        'revision': (latest?['revision'] ?? 0) + 1,
        'payload': payload,
      });
    }
    return entries.values.toList();
  } finally {
    client.close(force: true);
  }
}
