import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:r2drive_core/r2drive_core.dart';

import 'engine.dart';

class LocalVolume {
  final Engine engine;
  final String serverId;
  final String point;
  bool attached = true;
  final String address;
  LocalVolume(this.engine, this.serverId, this.point, this.address);
  static String location(Engine engine, Connection c) =>
      p.join(engine.state.path, 'volumes', component(c.name));
  static Future<LocalVolume> attach(
    Engine engine,
    Connection c,
    int gib,
  ) async {
    final parent = Directory(p.join(engine.state.path, 'volumes'));
    await parent.create(recursive: true);
    final dir = Directory(location(engine, c));
    if (await FileSystemEntity.type(dir.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      if (await FileSystemEntity.type(dir.path, followLinks: false) !=
              FileSystemEntityType.directory ||
          !await dir.list().isEmpty) {
        throw EngineError('Volume name already in use.');
      }
    } else {
      await dir.create();
    }
    final password = newId() + newId();
    final server = await engine.call('serve/start', {
      'type': 'webdav',
      'addr': '127.0.0.1:0',
      'fs': engine.fs(c),
      'user': 'drive',
      'pass': password,
      'vfs_cache_mode': 'full',
      'vfs_cache_max_size': '${gib}G',
      'vfs_cache_max_age': '24h',
      'vfs_write_back': '5s',
      'dir_cache_time': '60s',
      'read_only': c.readOnly,
    });
    final volume = LocalVolume(engine, server['id'], dir.path, server['addr']);
    try {
      final uri = Uri.parse('http://${server['addr']}/');
      if (uri.host != '127.0.0.1') {
        throw EngineError('Unexpected WebDAV address.');
      }
      final client = HttpClient()..findProxy = ((_) => 'DIRECT');
      try {
        final req = await client.openUrl('OPTIONS', uri);
        final response = await req.close();
        await response.drain<void>();
        if (response.statusCode != 401) {
          throw EngineError('Local WebDAV authentication check failed.');
        }
      } finally {
        client.close(force: true);
      }
      await engine.call('config/create', {
        'name': engine.volumeRemote(c),
        'type': 'webdav',
        'parameters': {
          'url': uri.toString(),
          'user': 'drive',
          'pass': password,
          'vendor': 'other',
        },
        'opt': {'obscure': true, 'nonInteractive': true},
      });
      // mount_webdav requires a terminal. Pass only the temporary loopback password, over stdin.
      final process = await Process.start(
        '/usr/bin/script',
        [
          '-q',
          '/dev/null',
          '/sbin/mount_webdav',
          '-i',
          '-v',
          c.name,
          uri.toString(),
          dir.path,
        ],
        environment: {
          'LC_ALL': 'C',
          'LANG': 'C',
          'PATH': '/usr/bin:/bin:/sbin',
        },
        includeParentEnvironment: false,
      );
      var output = '';
      process.stderr.drain<void>();
      process.stdout.transform(utf8.decoder).listen((data) {
        output += data;
        if (output.contains('Username:')) {
          output = '';
          process.stdin.writeln('drive');
        }
        if (output.contains('Password:')) {
          output = '';
          process.stdin.writeln(password);
        }
      });
      final code = await process.exitCode.timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          process.kill();
          return -1;
        },
      );
      if (code != 0 || !await volume.isMounted()) {
        throw EngineError(
          'macOS could not mount the WebDAV volume. Check the name and permissions.',
        );
      }
      return volume;
    } catch (_) {
      if (!await volume.isMounted()) {
        await volume.stop();
        await engine.call('config/delete', {'name': engine.volumeRemote(c)});
      }
      rethrow;
    }
  }

  Future<bool> isMounted() async {
    final physical = p.join(
      await Directory(p.dirname(point)).resolveSymbolicLinks(),
      p.basename(point),
    );
    final table = await Process.run('/sbin/mount', []);
    if (table.exitCode != 0) {
      throw EngineError('Unable to verify the mounted volume.');
    }
    final lines = table.stdout.toString().split('\n');
    for (final line in lines) {
      if (!line.contains(' on $physical (')) continue;
      if (!line.contains(' on $physical (webdav') || !line.contains(address)) {
        throw EngineError(
          'The mount location is now occupied by another volume.',
        );
      }
      return true;
    }
    return false;
  }

  Future<void> detach() async {
    if (attached && await isMounted()) {
      final result = await Process.run('/sbin/umount', [point]);
      if (result.exitCode != 0) {
        throw EngineError('Close open files before ejecting the volume.');
      }
    }
    attached = false;
  }

  Future<void> stop() async {
    await engine.call('serve/stop', {'id': serverId});
    try {
      await Directory(point).delete();
    } on FileSystemException {
      /* Never remove non-empty directories. */
    }
  }
}
