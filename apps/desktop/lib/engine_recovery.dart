part of 'engine.dart';

/// Stored only inside the encrypted desktop vault. A job number is unique
/// within an rclone execution, never across engine restarts.
extension EngineRecovery on Engine {
  Json get recoveryRecord => {
    'pid': _pid,
    'execution': execution,
    'socket': _socket?.path,
    'port': _url.port,
    'password': _password,
  };

  static Future<bool> _running(int id) async {
    if (Platform.isWindows) {
      final result = await Process.run('tasklist.exe', [
        '/fi',
        'PID eq $id',
        '/fo',
        'csv',
        '/nh',
      ]);
      if (result.exitCode != 0) {
        throw EngineError(
          'Windows could not check the previous storage process.',
        );
      }
      return result.stdout.toString().toLowerCase().contains(
        '"rclone.exe","$id"',
      );
    }
    final result = await Process.run('/bin/ps', ['-p', '$id', '-o', 'comm=']);
    if (result.exitCode == 1 && result.stdout.toString().trim().isEmpty) {
      return false;
    }
    if (result.exitCode != 0) {
      throw EngineError('Could not check the previous storage process.');
    }
    return p.basename(result.stdout.toString().trim()) == 'rclone';
  }

  Future<void> _verify() async {
    final paths = await call('config/paths');
    if (paths['config'] != '' ||
        !p.equals(paths['cache'], p.join(state.path, 'cache')) ||
        (await call('core/pid'))['pid'] != _pid) {
      throw EngineError('The storage process does not match this workspace.');
    }
    execution = (await call('job/list'))['executeId'];
  }

  Future<bool> _resume(Json record, List<Connection> drives) async {
    final id = record['pid'] as int;
    if (!await _running(id)) return false;
    _password = record['password'];
    _pid = id;
    if (Platform.isWindows) {
      final port = record['port'] as int;
      if (port < 1 || port > 65535) {
        throw EngineError('Invalid local storage port.');
      }
      _url = Uri.http('127.0.0.1:$port');
    } else {
      final path = record['socket'] as String;
      if (!p.equals(p.dirname(path), Directory.systemTemp.path) ||
          !p.basename(path).startsWith('r2-')) {
        throw EngineError('Cannot verify the running storage engine’s socket.');
      }
      _setSocket(Directory(path));
    }
    alive = true;
    try {
      await _verify().timeout(const Duration(seconds: 8));
      if (execution != record['execution']) throw const FormatException();
      final names =
          (await call('config/listremotes'))['remotes'] as List? ?? [];
      final byRemote = {for (final c in drives) remote(c): c};
      for (final name in names) {
        final c = byRemote[name];
        if (c != null) configured.add(c.id);
        if (c != null && c.linked) _links.add(c.id);
      }
      final mountsInfo =
          (await call('mount/listmounts'))['mountPoints'] as List? ?? [];
      for (final m in mountsInfo) {
        final c = byRemote[(m['Fs'] as String).split(':').first];
        if (c == null) throw const FormatException();
        mounts[c.id] = m['MountPoint'];
      }
      if (Platform.isMacOS) {
        final servers = (await call('serve/list'))['list'] as List? ?? [];
        for (final server in servers) {
          final params = server['params'];
          final c = byRemote[(params['fs'] as String).split(':').first];
          if (c == null ||
              params['type'] != 'webdav' ||
              mounts.containsKey(c.id)) {
            throw const FormatException();
          }
          final point = LocalVolume.location(this, c);
          final volume = LocalVolume(this, server['id'], point, server['addr']);
          volume.attached = await volume.isMounted();
          volumes[c.id] = volume;
          mounts[c.id] = point;
        }
      }
      resumed = true;
      return true;
    } catch (_) {
      alive = false;
      throw EngineError(
        'The previous engine is still running but could not be verified. No second writer was started. Close open files and retry after checking your volumes.',
      );
    }
  }

  /// Finder may eject the OS volume before rclone has drained its queue.
  /// Retain the server until write-back is complete.
  Future<bool> reconcile(Connection c) async {
    if (!mounts.containsKey(c.id) || busy.contains(c.id)) return false;
    final volume = volumes[c.id];
    if (volume != null) {
      if (await volume.isMounted()) return false;
      volume.attached = false;
      await eject(c);
      return true;
    }
    final points =
        (await call('mount/listmounts'))['mountPoints'] as List? ?? [];
    if (points.any((m) => m['MountPoint'] == mounts[c.id])) return false;
    final vfs = (await call('vfs/list'))['vfses'] as List? ?? [];
    if (vfs.any((name) => name.toString().startsWith('${remote(c)}:'))) {
      return false;
    }
    mounts.remove(c.id);
    return true;
  }

  Future<bool> checkAlive() async {
    if (!alive) return false;
    if (!resumed) return alive;
    if (!await _running(_pid)) {
      alive = false;
      return false;
    }
    return true;
  }
}
