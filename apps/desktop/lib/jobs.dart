import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:r2drive_core/r2drive_core.dart';

import 'edition.dart';
import 'engine.dart';
import 'store_transfer.dart';
import 'vault.dart';

enum Collision {
  fail('Stop on conflicts'),
  skip('Skip existing files'),
  replace('Replace existing files');

  const Collision(this.label);
  final String label;
}

class TransferRequest {
  final Connection? from, to;
  final String source, target;
  final bool directory, move;
  const TransferRequest(
    this.from,
    this.source,
    this.to,
    this.target, {
    this.directory = false,
    this.move = false,
  });
  Json record(Collision policy) => {
    'id': newId(),
    'from': from?.id,
    'source': source,
    'to': to?.id,
    'target': target,
    'directory': directory,
    'move': move,
    'state': 'Queued',
    'collision': move ? Collision.fail.name : policy.name,
  };
}

class Transfers extends ChangeNotifier {
  final Engine engine;
  final Vault vault;
  final List<Connection> connections;
  late final List<Json> jobs;
  bool polling = false, paused = false;
  int concurrency = 3;
  Collision collision = Collision.fail;
  final void Function() refresh;
  Transfers(this.engine, this.vault, this.connections, this.refresh) {
    final prefs = vault.read('transferSettings');
    concurrency = prefs?['concurrency'] ?? 3;
    collision = Collision.values.byName(prefs?['collision'] ?? 'fail');
    paused = prefs?['paused'] ?? false;
    jobs = vault.loadJobs();
    final changed = <Json>[];
    for (final j in jobs) {
      if (macStore && j['stage'] != null && !engine.resumed) {
        final stage = StoreTransfer.resume(j)!;
        unawaited(stage.discard(Map.of(j)));
        j.remove('stage');
        changed.add(j);
      }
      if (!active(j)) continue;
      if (engine.resumed &&
          j['execution'] == engine.execution &&
          j['job'] is int &&
          ['Copying', 'Stopping'].contains(j['state'])) {
        continue;
      }
      j['state'] = 'Interrupted';
      j['detail'] = 'Check the destination before retrying.';
      if (!changed.contains(j)) changed.add(j);
    }
    if (changed.isNotEmpty) vault.updateJobs(changed);
  }
  void configure({int? count, Collision? conflicts, bool? pause}) {
    if (count != null) concurrency = count.clamp(1, 8);
    if (conflicts != null) collision = conflicts;
    if (pause != null) paused = pause;
    vault.save('transferSettings', {
      'concurrency': concurrency,
      'collision': collision.name,
      'paused': paused,
    });
    notifyListeners();
  }

  bool active(Json j) => [
    'Queued',
    'Copying',
    'Starting',
    'Saving',
    'Stopping',
  ].contains(j['state']);
  bool busy(Connection c) =>
      jobs.any((j) => active(j) && (j['from'] == c.id || j['to'] == c.id));
  Connection? find(String? id) =>
      id == null ? null : connections.firstWhere((c) => c.id == id);
  void _save(Json j) {
    vault.updateJobs([j]);
    notifyListeners();
  }

  void clearHistory() {
    vault.updateJobs([], remove: jobs.where((j) => !active(j)));
    jobs.removeWhere((j) => !active(j));
    notifyListeners();
  }

  void retry(Json job) {
    if (active(job)) return;
    _checkPaths([job]);
    // A retry must not silently re-enable an old overwrite preference.
    if (job['collision'] == 'replace' && collision != Collision.replace) {
      job['collision'] = collision.name;
    }
    job['state'] = 'Queued';
    for (final key in [
      'detail',
      'job',
      'execution',
      'speed',
      'bytes',
      'total',
      'eta',
    ]) {
      job.remove(key);
    }
    _save(job);
  }

  Future<List<TransferRequest>> uploads(
    Iterable<String> paths,
    Connection to,
    String folder,
  ) async {
    engine.writable(to);
    final batch = <TransferRequest>[];
    final roots = <Connection, String>{};
    for (final drive in connections) {
      final point = engine.mounts[drive.id];
      if (point != null) {
        roots[drive] = await Directory(Platform.isWindows ? '$point/' : point)
            .resolveSymbolicLinks();
      }
    }
    for (final path in paths.toSet()) {
      if (!p.isAbsolute(path) || p.rootPrefix(path) == path) {
        throw EngineError('Drop a file or folder, not a whole drive.');
      }
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type != FileSystemEntityType.file &&
          type != FileSystemEntityType.directory) {
        throw EngineError(
          'Choose accessible files or folders without symbolic links.',
        );
      }
      final target = child(relative(folder), p.basename(path));
      final directory = type == FileSystemEntityType.directory;
      final FileSystemEntity entity = directory ? Directory(path) : File(path);
      final resolved = await entity.resolveSymbolicLinks();
      Connection? from;
      var source = path;
      for (final entry in roots.entries) {
        final drive = entry.key, root = entry.value;
        if (p.equals(root, resolved) || p.isWithin(resolved, root)) {
          throw EngineError(
            'Do not upload a drive or a folder containing a mount.',
          );
        }
        if (p.isWithin(root, resolved)) {
          from = drive;
          source = relative(
            p.split(p.relative(resolved, from: root)).join('/'),
          );
          break;
        }
      }
      batch.add(
        TransferRequest(from, source, to, target, directory: directory),
      );
    }
    if (batch.isEmpty) {
      throw EngineError('Drop files or folders from your computer.');
    }
    return batch;
  }

  void validate(Iterable<TransferRequest> requests) =>
      _checkPaths(requests.map((r) => r.record(collision)).toList());

  void enqueue(Iterable<TransferRequest> requests) {
    final records = requests.map((r) => r.record(collision)).toList();
    if (records.isEmpty) return;
    _checkPaths(records);
    vault.updateJobs(records);
    jobs.insertAll(0, records.reversed);
    notifyListeners();
  }

  void _checkPaths(List<Json> records) {
    final roots = {for (final c in connections) c.id: c};
    String path(String? id, String name) {
      final c = roots[id];
      if (id != null && c == null) {
        throw EngineError('The connection was removed. Start a new transfer.');
      }
      final root = c == null
          ? 'local'
          : '${c.provider.name}/${c.host}/${c.port}/${c.bucket}';
      return '$root/$name'.replaceAll('\\', '/').toLowerCase();
    }

    for (final j in records) {
      final source = roots[j['from']], dest = roots[j['to']];
      if (dest != null) engine.writable(dest);
      if (source != null) {
        if (engine.disconnected.contains(source.id)) {
          throw EngineError('Connect the source drive first.');
        }
        if (j['move'] == true) engine.writable(source);
      }
      if (source != null && dest != null) {
        final a = path(source.id, j['source']), b = path(dest.id, j['target']);
        if (a == b || b.startsWith('$a/')) {
          throw EngineError('Choose a different folder outside the selection.');
        }
      }
    }

    // A parent folder and any child overlap. Read-only sources can be shared.
    final writers = <String>{}, readers = <String>{};
    final below = <String>{}, writesBelow = <String>{};
    void reserve(String key, bool write) {
      bool conflicts(String k) =>
          writers.contains(k) || write && readers.contains(k);
      if (writesBelow.contains(key) ||
          write && below.contains(key) ||
          conflicts(key)) {
        throw EngineError(
          'Transfers overlap. Choose separate paths or wait for pending jobs.',
        );
      }
      for (var i = key.indexOf('/'); i >= 0; i = key.indexOf('/', i + 1)) {
        final parent = key.substring(0, i);
        if (conflicts(parent)) {
          throw EngineError('A folder transfer overlaps another job.');
        }
        below.add(parent);
        if (write) writesBelow.add(parent);
      }
      (write ? writers : readers).add(key);
    }

    for (final j in [...jobs.where(active), ...records]) {
      reserve(path(j['from'], j['source']), j['move'] == true);
      reserve(path(j['to'], j['target']), true);
    }
  }

  Future<void> stop(Json j) async {
    if (j['state'] == 'Queued') {
      j['state'] = 'Canceled';
      _save(j);
      return;
    }
    if (j['state'] == 'Copying') {
      await engine.call('job/stop', {'jobid': j['job']});
      if (j['state'] == 'Copying') j['state'] = 'Stopping';
      _save(j);
    }
  }

  Future<void> _start(Json j) async {
    j['state'] = 'Starting';
    j['execution'] = engine.execution;
    j.remove('job');
    final local =
        macStore && Platform.isMacOS && (j['from'] == null || j['to'] == null);
    final stage = local ? await StoreTransfer.create(j) : null;
    _save(j);
    await stage?.prepare(j);
    j['job'] = await engine.transfer(
      find(j['from']),
      j['from'] == null ? stage?.payload ?? j['source'] : j['source'],
      find(j['to']),
      j['to'] == null ? stage?.payload ?? j['target'] : j['target'],
      move: j['move'],
      directory: j['directory'],
      replace: j['collision'] == 'replace',
      skipExisting: j['collision'] == 'skip',
    );
    j['state'] = 'Copying';
    _save(j);
  }

  Future<bool> _poll(Json j) async {
    final state = await engine.call('job/status', {'jobid': j['job']});
    if (state['executeId'] != j['execution']) {
      throw EngineError(
        'Storage process changed. Verify the destination before retrying.',
      );
    }
    if (state['finished'] == true) {
      final stage = macStore ? StoreTransfer.resume(j) : null;
      if (stage != null) {
        if (state['success'] == true && j['to'] == null) {
          j['state'] = 'Saving';
          _save(j);
          await stage.publish(j);
        }
        await stage.discard(j);
      }
      j['state'] = state['success'] == true
          ? 'Complete'
          : j['state'] == 'Stopping'
          ? 'Canceled'
          : 'Failed';
      j['detail'] = state['success'] == true
          ? engine.mounts.containsKey(j['to'])
                ? 'Saved to volume. Check pending writes.'
                : null
          : engine.failure('Transfer', state['error'] ?? '').message;
      _save(j);
      return true;
    }
    final stats = await engine.call('core/stats', {'group': 'job/${j["job"]}'});
    j.addAll({
      'bytes': stats['bytes'],
      'total': stats['totalBytes'],
      'speed': stats['speed'],
      'eta': stats['eta'],
    });
    notifyListeners();
    return false;
  }

  Future<void> tick() async {
    if (polling) return;
    polling = true;
    try {
      var slots =
          concurrency -
          jobs
              .where((j) => ['Copying', 'Stopping'].contains(j['state']))
              .length;
      var changed = false;
      for (final j in jobs.reversed.where(active).toList()) {
        try {
          if (j['state'] == 'Queued') {
            if (paused || slots <= 0) continue;
            slots--;
            await _start(j);
          }
          if (await _poll(j)) changed = true;
        } catch (e) {
          if (j['state'] == 'Starting' || j['state'] == 'Saving') {
            if (macStore) await StoreTransfer.resume(j)?.discard(j);
            j['state'] = 'Failed';
          } else if (e is EngineError || !engine.alive) {
            j['state'] = 'Interrupted';
          } else {
            // Loss of a progress response does not cancel the underlying job.
            j['detail'] = 'Waiting for storage process…';
            notifyListeners();
            continue;
          }
          j['detail'] = e is EngineError
              ? e.message
              : e is FileSystemException && macStore
              ? 'Check free space and choose the local file or folder again.'
              : 'Check the connection and retry.';
          _save(j);
        }
      }
      if (changed) refresh();
    } finally {
      polling = false;
    }
  }
}
