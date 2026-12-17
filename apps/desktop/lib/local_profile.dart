part of 'engine.dart';

/// Only rclone opens its config. The primary engine sees a bucket-scoped WebDAV
/// root over a private macOS Unix socket.
extension LocalProfile on Engine {
  String _socketPath(String id, String kind) =>
      p.join(_socket!.path, '$kind${id.substring(0, 12)}');

  Future<Map<String, String>> _openProfile(Connection c) async {
    if (!Platform.isMacOS || _socket == null) {
      throw EngineError('This local profile requires macOS.');
    }
    final path = _socketPath(c.id, 'd');
    final rc = _socketPath(c.id, 'c');
    if (_links.contains(c.id)) await _closeProfile(c.id);
    final child = await Process.start(
      binary,
      [
        'serve',
        'webdav',
        '${c.localProfile}:${c.bucket}',
        if (profileConfig != null) '--config=$profileConfig',
        '--ask-password=false',
        if (c.readOnly) '--read-only',
        '--s3-directory-markers',
        '--s3-no-check-bucket',
        '--addr',
        'unix://$path',
        '--rc',
        '--rc-addr',
        'unix://$rc',
        '--dir-cache-time',
        '5s',
        '--log-level',
        'ERROR',
      ],
      includeParentEnvironment: false,
      environment: {
        'HOME': Platform.environment['HOME']!,
        'PATH': Platform.environment['PATH']!,
        'RCLONE_RC_USER': 'drive',
        'RCLONE_RC_PASS': _password,
      },
    );
    child.stdout.drain<void>();
    child.stderr.drain<void>();
    var exited = false;
    child.exitCode.then((_) {
      exited = true;
    });
    for (var i = 0; i < 120 && !exited; i++) {
      if (await FileSystemEntity.type(path) != FileSystemEntityType.notFound &&
          await FileSystemEntity.type(rc) != FileSystemEntityType.notFound) {
        _links.add(c.id);
        return {
          'url': 'http://localhost/',
          'vendor': 'other',
          'unix_socket': path,
        };
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    child.kill();
    throw EngineError(
      'Cannot open this local R2 profile. Check the rclone configuration.',
    );
  }

  Future<void> _closeProfile(String id) async {
    if (!_links.contains(id)) return;
    final rc = _socketPath(id, 'c');
    final client = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = (uri, _, _) => Socket.startConnect(
        InternetAddress(rc, type: InternetAddressType.unix),
        0,
      );
    try {
      final request = await client.postUrl(
        Uri.parse('http://localhost/core/quit'),
      );
      request.headers.set(
        'Authorization',
        'Basic ${base64Encode(utf8.encode('drive:$_password'))}',
      );
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      await response.drain<void>();
      if (response.statusCode != 200) {
        throw EngineError('Could not disconnect the local profile.');
      }
    } on SocketException {
      if (await FileSystemEntity.type(rc) != FileSystemEntityType.notFound) {
        rethrow;
      }
    } finally {
      client.close(force: true);
    }
    for (var i = 0; i < 60; i++) {
      if (await FileSystemEntity.type(rc) == FileSystemEntityType.notFound &&
          await FileSystemEntity.type(_socketPath(id, 'd')) ==
              FileSystemEntityType.notFound) {
        _links.remove(id);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    throw EngineError('Still closing the local profile. Retry in a moment.');
  }
}
