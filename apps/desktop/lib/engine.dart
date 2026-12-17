import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:r2drive_core/r2drive_core.dart';

import 'drivers.dart';
import 'edition.dart';
import 'webdav.dart';
part 'engine_recovery.dart';
part 'local_profile.dart';

Future<Json> _decodeLargeResponse(String body) =>
    Isolate.run(() => jsonDecode(body) as Json);

class EngineError implements Exception {
  final String message;
  EngineError(this.message);
  @override
  String toString() => message;
}

class Engine {
  final Directory state;
  final HttpClient _http = HttpClient()..findProxy = ((_) => 'DIRECT');
  String _password = newId() + newId();
  late final int _pid;
  String execution = '';
  bool resumed = false;
  late final Uri _url;
  bool alive = false;
  Directory? _socket;
  final volumes = <String, LocalVolume>{};
  final mounts = <String, String>{};
  final configured = <String>{};
  final busy = <String>{};
  final String? profileConfig;
  final _links = <String>{};
  final disconnected = <String>{};
  Engine(this.state, {this.profileConfig});

  String get binary {
    final bin = Platform.isWindows ? 'rclone.exe' : 'rclone';
    final bundled = p.join(p.dirname(Platform.resolvedExecutable), bin);
    if (macStore) return bundled;
    return File(bundled).existsSync() ? bundled : bin;
  }

  void _setSocket(Directory socket) {
    _socket = socket;
    final path = p.join(socket.path, 'rc');
    _http.connectionFactory = (uri, _, _) => Socket.startConnect(
      InternetAddress(path, type: InternetAddressType.unix),
      0,
    );
    _url = Uri.parse('http://localhost/');
  }

  Future<void> start({
    String? executable,
    Json? previous,
    List<Connection> drives = const [],
  }) async {
    if (previous != null && await _resume(previous, drives)) return;
    final file = executable ?? binary;
    String addr = '127.0.0.1:0';
    if (!Platform.isWindows) {
      _setSocket(await Directory.systemTemp.createTemp('r2-'));
      addr = 'unix://${p.join(_socket!.path, "rc")}';
    }
    final env = {
      for (final e in Platform.environment.entries)
        if (!e.key.toUpperCase().startsWith(
          RegExp('^(RCLONE_|AWS_|HTTP_PROXY|HTTPS_PROXY|ALL_PROXY)'),
        ))
          e.key: e.value,
      'RCLONE_RC_USER': 'drive',
      'RCLONE_RC_PASS': _password,
    };
    final process = await Process.start(
      file,
      [
        'rcd',
        '--config=',
        '--rc-addr',
        addr,
        '--cache-dir',
        p.join(state.path, 'cache'),
        '--log-level',
        'NOTICE',
        '--rc-job-expire-duration',
        '30m',
        '--rc-job-expire-interval',
        '1m',
      ],
      environment: env,
      includeParentEnvironment: false,
    );
    _pid = process.pid;
    alive = true;
    final ready = Completer<void>();
    process.stdout.drain<void>();
    process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (ready.isCompleted) return;
          if (Platform.isWindows) {
            final m = RegExp(r'http://127\.0\.0\.1:\d+').firstMatch(line);
            if (m == null) return;
            _url = Uri.parse(m.group(0)!);
          } else if (!line.contains('Serving remote control')) {
            return;
          }
          ready.complete();
        });
    process.exitCode.then((_) {
      alive = false;
      if (!ready.isCompleted) {
        ready.completeError(
          EngineError('rclone could not start. Check the installed version.'),
        );
      }
    });
    try {
      if (!Platform.isWindows) {
        for (var i = 0; i < 100 && !ready.isCompleted; i++) {
          if (await FileSystemEntity.type(p.join(_socket!.path, "rc")) !=
              FileSystemEntityType.notFound) {
            ready.complete();
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
      await ready.future.timeout(const Duration(seconds: 10));
      await _verify();
    } catch (_) {
      alive = false;
      process.kill();
      rethrow;
    }
  }

  Future<Json> call(String method, [Json params = const {}]) async {
    if (!alive) {
      throw EngineError(
        'Storage engine stopped. Restart r2Drive to reconnect.',
      );
    }
    final req = await _http.postUrl(_url.resolve('/$method'));
    req.headers.set(
      'Authorization',
      'Basic ${base64Encode(utf8.encode("drive:$_password"))}',
    );
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(params));
    final res = await req.close().timeout(const Duration(minutes: 2));
    final body = await utf8.decoder.bind(res).join();
    if (res.statusCode != 200) throw failure(method, body);
    if (method == 'operations/list' && body.length > 256 * 1024) {
      return _decodeLargeResponse(body);
    }
    return jsonDecode(body) as Json;
  }

  EngineError failure(String method, String detail) {
    final d = detail.toLowerCase();
    // RC errors can echo the entire request, including credentials.
    return EngineError(switch (d) {
      _
          when d.contains('accessdenied') ||
              d.contains('403') ||
              d.contains('forbidden') =>
        'Access denied. Check the bucket, region and key permissions.',
      _ when d.contains('host key') || d.contains('knownhosts') =>
        'SSH identity check failed. Verify the server key independently.',
      _ when d.contains('not found') || d.contains('nosuch') =>
        'Item or bucket not found. Refresh the folder and check its path.',
      _ when d.contains('immutable') || d.contains('destination exist') => 'The destination exists. Choose a different name or change transfer preferences.',
      _ when method.startsWith('mount/') => 'Mount operation failed. Check the filesystem driver, mount location and open files.',
      _ => '$method failed. Verify connectivity, permissions and settings.',
    });
  }

  String remote(Connection c) {
    // rclone rejects a name whose first hyphen is its last character.
    // Preserve every usable cache name. IDs are always 24 characters.
    final name = 'drive${c.id}';
    return name.indexOf('-') == name.length - 1 ? '${name}x' : name;
  }

  String fs(Connection c) {
    if (c.sample) {
      if (!macStore) throw EngineError('Sample files are not bundled.');
      return p.join(
        p.dirname(p.dirname(Platform.resolvedExecutable)),
        'Resources',
        'Sample Drive',
      );
    }
    return '${remote(c)}:${c.linked ? "" : c.bucket}';
  }

  Future<void> connect(Connection c) async {
    if (macStore && c.linked) {
      throw EngineError('Add a bucket directly in the Mac App Store edition.');
    }
    if (disconnected.contains(c.id)) {
      throw EngineError('Connect this drive first.');
    }
    if (c.sample || configured.contains(c.id)) return;
    final params = <String, String>{};
    if (c.linked) {
      params.addAll(await _openProfile(c));
    } else if (c.ssh) {
      final known = File(p.join(state.path, '${c.id}.hosts'));
      await known.writeAsString(
        '${c.port == 22 ? c.host : "[${c.host}]:${c.port}"} ${c.hostKey}\n',
        flush: true,
      );
      params.addAll({
        'host': c.host,
        'port': '${c.port}',
        'user': c.access,
        if (c.sshKey.isEmpty) 'pass': c.secret,
        if (c.sshKey.isNotEmpty)
          'key_pem': c.sshKey.replaceAll('\r', '').replaceAll('\n', r'\n'),
        if (c.sshKey.isNotEmpty && c.secret.isNotEmpty)
          'key_file_pass': c.secret,
        'known_hosts_file': known.path,
        'shell_type': 'none',
        'disable_hashcheck': 'true',
      });
    } else {
      params.addAll({
        'provider': switch (c.provider) {
          Provider.r2 => 'Cloudflare',
          Provider.aws => 'AWS',
          _ => 'Other',
        },
        'access_key_id': c.access,
        'secret_access_key': c.secret,
        'session_token': c.token,
        'region': c.region,
        if (c.provider != Provider.aws) 'endpoint': c.endpoint,
        'no_check_bucket': 'true',
        'directory_markers': 'true',
        'env_auth': 'false',
      });
    }
    try {
      await call('config/create', {
        'name': remote(c),
        'type': c.linked
            ? 'webdav'
            : c.ssh
            ? 'sftp'
            : 's3',
        'parameters': params,
        'opt': {'obscure': true, 'nonInteractive': true},
      });
      configured.add(c.id);
    } catch (_) {
      if (c.linked) await _closeProfile(c.id);
      rethrow;
    }
  }

  Future<void> forget(Connection c) async {
    if (mounts.containsKey(c.id)) throw EngineError('Eject the volume first.');
    if (configured.contains(c.id)) {
      await call('fscache/clear');
      await call('config/delete', {'name': remote(c)});
      configured.remove(c.id);
    }
    if (c.linked) await _closeProfile(c.id);
  }

  // A mounted drive has one writer. Use its VFS for reads as well, so a drop,
  // preview or rename sees files still waiting for cloud write-back.
  String volumeRemote(Connection c) => 'volume${c.id}x';

  Future<String> workspaceFs(Connection c) async {
    await connect(c);
    if (busy.contains(c.id)) {
      throw EngineError('Wait for the volume operation to finish.');
    }
    final point = mounts[c.id];
    if (point == null) return fs(c);
    final volume = volumes[c.id];
    if (volume != null) {
      if (volume.attached && await volume.isMounted()) {
        // A separate in-memory WebDAV client uses the exact same local server
        // as Finder. It cannot fall through to the empty mount directory.
        return '${volumeRemote(c)}:';
      }
    } else {
      final points =
          (await call('mount/listmounts'))['mountPoints'] as List? ?? [];
      final root = Platform.isWindows ? '$point/' : point;
      if (points.any(
            (m) =>
                m['MountPoint'] == point &&
                (m['Fs'] as String).split(':').first == remote(c),
          ) &&
          await Directory(root).exists()) {
        return root;
      }
    }
    throw EngineError('Volume detached. Finish ejecting it and try again.');
  }

  Future<List<Json>> list(
    Connection c,
    String path, {
    bool recursive = false,
  }) async {
    final result = await call('operations/list', {
      'fs': await workspaceFs(c),
      'remote': relative(path),
      'opt': {'recurse': recursive, 'noMimeType': true},
    });
    return (result['list'] as List).cast<Json>();
  }

  void writable(Connection c) {
    if (c.readOnly) throw EngineError('This connection is read-only.');
    if (disconnected.contains(c.id) || busy.contains(c.id)) {
      throw EngineError('Connect this drive and wait for it to be ready.');
    }
  }

  Future<void> change(Connection c, String action, String path) async {
    writable(c);
    if (path.isEmpty || !['mkdir', 'deletefile', 'rmdir'].contains(action)) {
      throw ArgumentError('Invalid action');
    }
    final target = await workspaceFs(c);
    final name = relative(path);
    if (action == 'mkdir' && await exists(target, name)) {
      throw EngineError('A file or folder already has this name.');
    }
    if (action == 'rmdir' && (await list(c, name)).isNotEmpty) {
      throw EngineError('This folder still contains files. Empty it first.');
    }
    await call('operations/$action', {'fs': target, 'remote': name});
  }

  Future<bool> exists(String root, String name) async {
    final stat = await call('operations/stat', {'fs': root, 'remote': name});
    return stat['item'] != null;
  }

  Future<String> link(Connection c, String path) async {
    if (c.sample) throw EngineError('Sample files have no public links.');
    return (await call('operations/publiclink', {
      'fs': fs(c),
      'remote': relative(path),
      'expire': '1h',
    }))['url'];
  }

  Future<int> transfer(
    Connection? from,
    String source,
    Connection? to,
    String target, {
    bool move = false,
    bool directory = false,
    bool replace = false,
    bool skipExisting = false,
  }) async {
    if (to != null) {
      writable(to);
      await connect(to);
    }
    if (from != null) {
      if (move) writable(from);
      await connect(from);
    }
    if (from == null && to == null) throw ArgumentError();
    if (move && (from == null || to == null)) {
      throw EngineError('Local transfers must keep the original.');
    }
    if (move &&
        from!.id != to!.id &&
        (mounts.containsKey(from.id) || mounts.containsKey(to.id))) {
      throw EngineError(
        'Copy across mounted drives, then verify the upload before deleting the original.',
      );
    }
    final src = from == null ? p.dirname(source) : await workspaceFs(from);
    final dest = to == null ? p.dirname(target) : await workspaceFs(to);
    final name = from == null ? p.basename(source) : relative(source);
    final out = to == null ? p.basename(target) : relative(target);
    if (move && (replace || skipExisting)) {
      throw ArgumentError('Move must protect the destination.');
    }
    final sameRoot =
        from != null &&
        to != null &&
        from.provider == to.provider &&
        from.host == to.host &&
        from.bucket == to.bucket &&
        from.port == to.port;
    if (sameRoot && (name == out || out.startsWith('$name/'))) {
      throw EngineError('Choose a different destination.');
    }
    if (name.isEmpty || out.isEmpty) {
      throw EngineError('Select a file or folder inside the drive.');
    }
    if (!replace && !skipExisting && await exists(dest, out)) {
      throw EngineError(
        'Choose a new destination. A file or folder already exists.',
      );
    }
    if (to == null &&
        await FileSystemEntity.type(target, followLinks: false) ==
            FileSystemEntityType.link) {
      throw EngineError('Refusing to overwrite a local link.');
    }
    final result = await call(
      directory
          ? 'sync/${move ? "move" : "copy"}'
          : 'operations/${move ? "move" : "copy"}file',
      {
        'srcFs': directory
            ? (from == null ? source : p.posix.join(src, name))
            : src,
        'dstFs': directory
            ? (to == null ? target : p.posix.join(dest, out))
            : dest,
        if (directory) 'createEmptySrcDirs': true,
        if (directory && move) 'deleteEmptySrcDirs': true,
        if (!directory) 'srcRemote': name,
        if (!directory) 'dstRemote': out,
        '_async': true,
        '_config': {
          'Immutable': !replace && !skipExisting,
          'IgnoreExisting': skipExisting,
          if (replace) 'IgnoreTimes': true,
        },
      },
    );
    return result['jobid'];
  }

  Future<void> mount(
    Connection c,
    String point, {
    bool fskit = false,
    bool webdav = true,
    int gib = 10,
    bool network = false,
  }) async {
    if (macStore) {
      throw EngineError(
        'Finder mounts are unavailable in the Mac App Store edition.',
      );
    }
    if (!busy.add(c.id)) return;
    try {
      await connect(c);
      if (mounts.containsKey(c.id)) return;
      if (Platform.isMacOS && webdav) {
        final volume = await LocalVolume.attach(this, c, gib);
        mounts[c.id] = volume.point;
        volumes[c.id] = volume;
        return;
      }
      if (Platform.isWindows) {
        if (!driveLetters().contains(point)) {
          throw EngineError('Choose an unused drive letter D through Z.');
        }
      } else {
        if (!driverDetected) {
          throw EngineError(
            'Install macFUSE from macfuse.io before mounting. Browsing works without it.',
          );
        }
        if (point != '/Volumes/${component(c.name)}' ||
            await FileSystemEntity.type(point, followLinks: false) !=
                FileSystemEntityType.notFound) {
          throw EngineError('This volume name is already in use.');
        }
      }
      await call('mount/mount', {
        'mountPoint': point,
        'mountType': 'cmount',
        'fs': fs(c),
        'mountOpt': {
          'VolumeName': c.name,
          'NetworkMode': network,
          if (fskit) 'ExtraOptions': ['backend=fskit'],
        },
        'vfsOpt': {
          'CacheMode': 3,
          'CacheMaxSize': gib * 1073741824,
          'CacheMaxAge': 86400000000000,
          'DirCacheTime': 60000000000,
          'WriteBack': 5000000000,
          'ReadOnly': c.readOnly,
        },
      });
      mounts[c.id] = point;
    } finally {
      busy.remove(c.id);
    }
  }

  Future<Json> status(Connection c) => call('vfs/stats', {'fs': fs(c)});
  Future<void> flush(Connection c) async {
    final remote = fs(c);
    final items = await call('vfs/queue', {'fs': remote});
    for (final item in items['queue'] ?? []) {
      await call('vfs/queue-set-expiry', {
        'fs': remote,
        'id': item['id'],
        'expiry': -1,
      });
    }
  }

  Future<void> eject(Connection c) async {
    if (!busy.add(c.id)) {
      throw EngineError('Wait for the current mount operation.');
    }
    try {
      final stats = await status(c);
      final disk = stats['diskCache'];
      if (stats['inUse'] > 1 ||
          disk == null ||
          disk['uploadsInProgress'] != 0 ||
          disk['uploadsQueued'] != 0 ||
          disk['erroredFiles'] != 0 ||
          disk['outOfSpace'] == true) {
        throw EngineError(
          'Close open files and wait for pending or failed writes before ejecting.',
        );
      }
      final volume = volumes[c.id];
      if (volume != null) {
        await volume.detach();
        final after = (await status(c))['diskCache'];
        if (after['uploadsInProgress'] != 0 ||
            after['uploadsQueued'] != 0 ||
            after['erroredFiles'] != 0) {
          throw EngineError(
            'Writes are still pending. Retry eject after upload.',
          );
        }
        await volume.stop();
        volumes.remove(c.id);
        mounts.remove(c.id);
        await call('config/delete', {'name': volumeRemote(c)});
      } else {
        final point = mounts[c.id]!;
        await call('mount/unmount', {'mountPoint': point});
        // WinFsp can acknowledge unmount before Windows removes the drive
        // letter. Keep the UI busy through teardown, but never assume a
        // letter is ours if Windows has already reassigned it.
        if (Platform.isWindows) {
          await waitForLetter(point, driveLetters);
        }
      }
      mounts.remove(c.id);
    } finally {
      busy.remove(c.id);
    }
  }

  Future<void> close() async {
    if (mounts.isNotEmpty || busy.isNotEmpty) {
      throw EngineError('Eject mounted drives before quitting.');
    }
    if (alive) await call('core/quit');
    for (final id in _links.toList()) {
      await _closeProfile(id);
    }
    alive = false;
    _http.close(force: true);
    if (_socket != null) {
      final socket = File(p.join(_socket!.path, 'rc'));
      try {
        await socket.delete();
      } on FileSystemException {
        /* Already unlinked by rclone. */
      }
      try {
        await _socket!.delete();
      } on FileSystemException {
        /* Preserve any unrelated files. */
      }
    }
  }
}
