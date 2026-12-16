export 'preview_kind.dart';
import 'dart:convert';
import 'dart:math';

part 'palettes.dart';

typedef Json = Map<String, dynamic>;

enum Style { shad, retro, comic }

class DriveSwatch {
  final DriveColors light, dark;
  const DriveSwatch(this.light, this.dark);
}

class DriveColors {
  final int primary, onPrimary, paper, ink, panel, line, backdrop;
  const DriveColors(
    this.primary,
    this.onPrimary,
    this.paper,
    this.ink,
    this.panel,
    this.line,
    this.backdrop,
  );
}

String paletteLabel(String value) {
  final label = value.replaceAllMapped(
    RegExp('[A-Z]'),
    (m) => ' ${m.group(0)}',
  );
  return label[0].toUpperCase() + label.substring(1);
}

String selectedPalette(Style style, String? requested) {
  final options = palettes[style]!;
  return options.containsKey(requested) ? requested! : options.keys.first;
}

enum Provider { r2, aws, s3, sftp, sample }

String newId() =>
    base64Url.encode(List.generate(18, (_) => Random.secure().nextInt(256)));

String component(String name) {
  if (name.isEmpty ||
      name.trim() != name ||
      name.endsWith('.') ||
      RegExp(r'[\x00-\x1f<>:"/\\|?*]').hasMatch(name) ||
      RegExp(
        r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
        caseSensitive: false,
      ).hasMatch(name)) {
    throw const FormatException('Choose a portable file or volume name.');
  }
  return name;
}

String child(String path, String name) =>
    path.isEmpty ? component(name) : '$path/${component(name)}';
String parent(String path) => (path.split('/')..removeLast()).join('/');
String relative(String path) =>
    path.isEmpty ? '' : path.split('/').map(component).join('/');

class Connection {
  // Only the app may construct this local drive. It has no external endpoint.
  static const sampleId = 'offline_sample_drive_001';
  bool get sample => provider == Provider.sample;
  bool get shareable => !linked && !sample;
  const Connection.sample()
    : id = sampleId,
      name = 'Sample drive',
      provider = Provider.sample,
      host = '',
      bucket = '',
      access = '',
      secret = '',
      region = '',
      token = '',
      hostKey = '',
      port = 0,
      readOnly = true,
      localProfile = '',
      sshKey = '';
  final String id, name, host, bucket, access, secret, region, token, hostKey;
  final int port;
  final Provider provider;
  final bool readOnly;
  final String localProfile;
  bool get linked => localProfile.isNotEmpty;
  final String sshKey;
  bool get ssh => provider == Provider.sftp;
  String get root => ssh ? bucket : '$bucket/';
  String get endpoint => switch (provider) {
    Provider.r2 => 'https://$host.r2.cloudflarestorage.com',
    Provider.aws => 'https://s3.$region.amazonaws.com',
    _ => host,
  };
  Connection({
    required this.id,
    required this.provider,
    required this.name,
    required this.host,
    required this.bucket,
    required this.access,
    required this.secret,
    this.region = 'auto',
    this.token = '',
    this.hostKey = '',
    this.sshKey = '',
    this.port = 22,
    this.readOnly = false,
    this.localProfile = '',
  }) {
    component(name);
    if (sample || id == sampleId) {
      throw const FormatException('The sample drive cannot be imported.');
    }
    if (linked &&
        (provider != Provider.r2 ||
            !readOnly ||
            !RegExp(
              r'^[a-zA-Z0-9_][a-zA-Z0-9_. -]{0,127}$',
            ).hasMatch(localProfile) ||
            access.isNotEmpty ||
            secret.isNotEmpty ||
            token.isNotEmpty)) {
      throw const FormatException('Invalid local R2 profile.');
    }
    if (!RegExp(r'^[\w-]{24}$').hasMatch(id) ||
        name.length > 60 ||
        (!linked && (access.isEmpty || (secret.isEmpty && sshKey.isEmpty))) ||
        [
          access,
          secret,
          token,
          host,
          bucket,
          region,
        ].any((x) => x.contains(RegExp(r'[\x00-\x1f]'))))
      throw const FormatException('Check the connection name and keys.');
    if (sshKey.isNotEmpty &&
        (!ssh ||
            !sshKey.startsWith('-----BEGIN ') ||
            !sshKey.contains('PRIVATE KEY-----') ||
            sshKey.length > 32768))
      throw const FormatException('Select a PEM or OpenSSH private key.');
    if (ssh) {
      if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9.-]*$').hasMatch(host) ||
          port < 1 ||
          port > 65535 ||
          !RegExp(
            r'^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/]+=*$',
          ).hasMatch(hostKey))
        throw const FormatException(
          'Enter host and trusted SSH public host key (algorithm and base64).',
        );
      if (bucket != '/' && bucket.isNotEmpty)
        relative(bucket.startsWith('/') ? bucket.substring(1) : bucket);
    } else {
      if (!RegExp(r'^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$').hasMatch(bucket) ||
          bucket.contains('..'))
        throw const FormatException('Invalid bucket name.');
      if (!RegExp(r'^[a-z0-9-]+$').hasMatch(region))
        throw const FormatException('Invalid region.');
      if (provider == Provider.r2 &&
          !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(host))
        throw const FormatException('Use the 32-character R2 account ID.');
      if (provider == Provider.s3) {
        final url = Uri.tryParse(host);
        if (url == null ||
            url.host.isEmpty ||
            url.userInfo.isNotEmpty ||
            url.path.isNotEmpty ||
            url.hasQuery ||
            url.hasFragment ||
            !(url.scheme == 'https' ||
                (url.scheme == 'http' && url.host == '127.0.0.1')))
          throw const FormatException('Enter an HTTPS origin without a path.');
      }
    }
  }
  Json get json {
    if (sample) throw StateError('The sample drive cannot be exported.');
    return {
      'id': id,
      'provider': provider.name,
      'name': name,
      'host': host,
      'bucket': bucket,
      'access': access,
      'secret': secret,
      'region': region,
      'token': token,
      'hostKey': hostKey,
      'sshKey': sshKey,
      'port': port,
      'readOnly': readOnly,
      if (linked) 'localProfile': localProfile,
    };
  }

  factory Connection.from(Json data, {bool imported = false}) => Connection(
    id: imported ? newId() : data['id'],
    provider: Provider.values.byName(data['provider']),
    name: data['name'],
    host: data['host'],
    bucket: data['bucket'],
    access: data['access'],
    secret: data['secret'],
    region: data['region'],
    token: data['token'],
    hostKey: data['hostKey'],
    sshKey: data['sshKey'] ?? '',
    port: data['port'],
    readOnly: data['readOnly'],
    localProfile: imported ? '' : data['localProfile'] ?? '',
  );
}
