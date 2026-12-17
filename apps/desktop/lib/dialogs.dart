import 'package:file_selector/file_selector.dart';

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:r2drive_core/r2drive_core.dart';

import 'package:url_launcher/url_launcher.dart';

import 'drivers.dart';
import 'engine.dart';

Future<bool> confirm(
  BuildContext context,
  String title,
  String body,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: SizedBox(width: 400, child: Text(body)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> prompt(
  BuildContext context,
  String title, {
  String? hint,
  bool secret = false,
  String value = '',
}) async {
  final input = TextEditingController(text: value);
  return showDialog<String>(
    context: context,
    builder: (ctx) {
      void save() {
        if (input.text.isNotEmpty || !secret) Navigator.pop(ctx, input.text);
      }

      return AlertDialog(
        scrollable: true,
        title: Text(title),
        content: SizedBox(
          width: 420,
          child: TextField(
            autofocus: true,
            obscureText: secret,
            controller: input,
            onSubmitted: (_) => save(),
            decoration: InputDecoration(
              hintText: hint ?? (secret ? 'At least 12 characters' : null),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(onPressed: save, child: const Text('Continue')),
        ],
      );
    },
  );
}

class ConnectDialog extends StatefulWidget {
  final Provider initial;
  final Engine engine;
  final Connection? imported;
  const ConnectDialog(this.engine, this.initial, {this.imported, super.key});
  @override
  State<ConnectDialog> createState() => _ConnectDialogState();
}

class _ConnectDialogState extends State<ConnectDialog> {
  late final seed = widget.imported;
  late final provider = seed?.provider ?? widget.initial;
  late final fields = <String, TextEditingController>{
    for (final k in [
      'name',
      'host',
      'bucket',
      'access',
      'secret',
      'region',
      'token',
      'hostKey',
      'port',
    ])
      k: TextEditingController(
        text:
            seed?.json[k]?.toString() ??
            switch (k) {
              'region' => provider == Provider.aws ? 'us-east-1' : 'auto',
              'port' => '22',
              _ => '',
            },
      ),
  };
  late bool readOnly = seed?.readOnly ?? false;
  late String keyData = seed?.sshKey ?? '';
  bool testing = false;
  Future<void> selectKey() async {
    if (keyData.isNotEmpty) {
      setState(() => keyData = '');
      return;
    }
    try {
      final file = await openFile();
      if (file == null) return;
      if (await file.length() > 32768) throw const FormatException();
      final content = await file.readAsString();
      if (mounted) {
        setState(() {
          keyData = content;
          fields['secret']!.clear();
        });
      }
    } catch (_) {
      if (mounted) setState(() => error = 'Could not open private key.');
    }
  }

  String? error;
  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  String val(String k) => fields[k]!.text.trim();
  Future<void> test() async {
    setState(() {
      testing = true;
      error = null;
    });
    Connection? candidate;
    try {
      final c = Connection(
        id: newId(),
        provider: provider,
        name: val('name'),
        host: val('host'),
        bucket: val('bucket'),
        access: val('access'),
        secret: fields['secret']!.text,
        region: val('region'),
        token: val('token'),
        hostKey: val('hostKey'),
        sshKey: keyData,
        port: int.tryParse(val('port')) ?? 0,
        readOnly: readOnly,
      );
      candidate = c;
      await widget.engine.list(c, '');
      if (mounted) Navigator.pop(context, c);
    } catch (e) {
      if (mounted) {
        setState(() {
          testing = false;
          error = e is FormatException ? e.message : e.toString();
        });
      }
      if (candidate != null) await widget.engine.forget(candidate);
    }
  }

  Widget field(String key, String title, {bool secret = false, String? hint}) =>
      Padding(
        padding: const EdgeInsets.only(top: 15),
        child: TextField(
          controller: fields[key],
          enabled: !testing,
          obscureText: secret,
          autofocus: key == 'name',
          decoration: InputDecoration(labelText: title, hintText: hint),
        ),
      );
  @override
  Widget build(BuildContext context) {
    final ssh = provider == Provider.sftp;
    return AlertDialog(
      title: Text(
        '${seed == null ? "Connect" : "Import"} ${provider.name.toUpperCase()}',
      ),
      content: SizedBox(
        width: 445,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                seed != null
                    ? 'Verify the host and scope before testing. The provider controls actual access.'
                    : ssh
                    ? 'Obtain the server’s public host key from its administrator.'
                    : 'Use a separate access key limited to this bucket.',
              ),
              field('name', 'Drive name', hint: 'Media'),
              if (provider != Provider.aws)
                field(
                  'host',
                  ssh
                      ? 'Hostname'
                      : provider == Provider.r2
                      ? 'Cloudflare account ID'
                      : 'Endpoint origin',
                ),
              if (ssh) field('port', 'Port'),
              field('bucket', ssh ? 'Root directory (optional)' : 'Bucket'),
              if (provider == Provider.aws || provider == Provider.s3)
                field('region', 'Region'),
              field('access', ssh ? 'Username' : 'Access key ID'),
              field(
                'secret',
                ssh
                    ? (keyData.isEmpty
                          ? 'Password'
                          : 'Private key passphrase (optional)')
                    : 'Secret access key',
                secret: true,
              ),
              if (ssh)
                TextButton(
                  onPressed: testing ? null : selectKey,
                  child: Text(
                    keyData.isEmpty
                        ? 'Use a private key'
                        : 'Remove private key',
                  ),
                ),
              if (ssh)
                field(
                  'hostKey',
                  'Trusted SSH public host key',
                  hint: 'ssh-ed25519 AAAA…',
                ),
              if (provider == Provider.aws)
                field('token', 'Session token (optional)', secret: true),
              CheckboxListTile(
                value: readOnly,
                contentPadding: EdgeInsets.zero,
                title: const Text('Read only in r2Drive'),
                onChanged: testing
                    ? null
                    : (v) => setState(() => readOnly = v!),
              ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (testing) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: testing ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: testing ? null : test,
          child: const Text('Test and save'),
        ),
      ],
    );
  }
}

class DriveLetterPicker extends StatelessWidget {
  const DriveLetterPicker({
    super.key,
    required this.available,
    required this.letter,
    required this.onChanged,
  });

  final List<String> available;
  final String? letter;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<String>(
    initialValue: letter,
    isExpanded: true,
    decoration: const InputDecoration(labelText: 'Drive letter'),
    hint: const Text('No free drive letters', overflow: TextOverflow.ellipsis),
    items: [
      for (final entry in available)
        DropdownMenuItem(value: entry, child: Text(entry)),
    ],
    onChanged: available.isEmpty ? null : onChanged,
  );
}

Future<Json?> mountSettings(
  BuildContext context,
  Connection c,
  Json options,
) async {
  bool webdav = options['webdav'] ?? Platform.isMacOS;
  bool fs = options['fskit'] ?? Platform.isMacOS,
      network = options['network'] ?? false,
      auto = options['auto'] ?? false;
  int limit = options['limit'] ?? 10;
  final available = driveLetters();
  final requested = options['point'];
  String? letter = available.contains(requested)
      ? requested
      : available.firstOrNull;
  return showDialog<Json>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => AlertDialog(
        scrollable: true,
        title: Text('Mount ${c.name}'),
        content: SizedBox(
          width: 430,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                Platform.isWindows
                    ? (driverDetected
                          ? 'WinFsp detected. Choose a free drive letter.'
                          : 'WinFsp was not found in the usual location. Install it before mounting.')
                    : webdav
                    ? 'Built-in macOS WebDAV with authenticated loopback access.'
                    : 'Requires macFUSE from macfuse.io. FSKit requires macOS 15.4 or later.',
              ),
              const SizedBox(height: 12),
              Text(
                c.readOnly
                    ? 'Read only. Change access in Drive options before mounting to allow writes.'
                    : 'Read and write. Drop files into the volume or the app. Wait for pending writes before ejecting.',
              ),
              const SizedBox(height: 18),
              if (Platform.isMacOS)
                CheckboxListTile(
                  value: webdav,
                  title: const Text('Use built-in WebDAV'),
                  onChanged: (v) => update(() => webdav = v!),
                ),
              if (!webdav && !driverDetected)
                TextButton.icon(
                  onPressed: () => launchUrl(
                    Uri.parse(
                      Platform.isWindows
                          ? 'https://winfsp.dev/'
                          : 'https://macfuse.io/',
                    ),
                    mode: LaunchMode.externalApplication,
                  ),
                  icon: const Icon(Icons.open_in_new, size: 15),
                  label: Text(
                    Platform.isWindows ? 'Get WinFsp' : 'Get macFUSE',
                  ),
                ),
              if (Platform.isWindows)
                DriveLetterPicker(
                  available: available,
                  letter: letter,
                  onChanged: (v) => update(() => letter = v),
                ),
              if (Platform.isMacOS && !webdav)
                SelectableText('/Volumes/${c.name}'),
              if (Platform.isMacOS && !webdav)
                CheckboxListTile(
                  value: fs,
                  title: const Text('Use FSKit'),
                  onChanged: (v) => update(() => fs = v!),
                ),
              if (Platform.isWindows)
                CheckboxListTile(
                  value: network,
                  title: const Text('Show as network drive'),
                  onChanged: (v) => update(() => network = v!),
                ),
              CheckboxListTile(
                value: auto,
                title: const Text('Mount when r2Drive starts'),
                onChanged: (v) => update(() => auto = v!),
              ),
              Text('Local cache budget   $limit GiB'),
              Slider(
                min: 1,
                max: 100,
                divisions: 99,
                value: limit.toDouble(),
                onChanged: (v) => update(() => limit = v.round()),
              ),
              const Text(
                'The disk cache can contain unencrypted file data. Eject safely to finish uploads.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: Platform.isWindows && letter == null
                ? null
                : () => Navigator.pop(ctx, {
                    'point': Platform.isWindows ? letter : '/Volumes/${c.name}',
                    'fskit': fs,
                    'webdav': webdav,
                    'network': network,
                    'limit': limit,
                    'auto': auto,
                  }),
            child: const Text('Mount'),
          ),
        ],
      ),
    ),
  );
}
