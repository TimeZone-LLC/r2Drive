import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:r2drive_core/r2drive_core.dart';

import 'engine.dart';

// The app owns the picker grant. A running helper inherits only the static
// sandbox, so its local endpoint must always be inside the app container.
class StoreTransfer {
  final Directory folder;
  String get payload => p.join(folder.path, 'payload');
  StoreTransfer._(this.folder);

  static Future<StoreTransfer> create(Json job) async {
    if (job['move'] == true) {
      throw EngineError('Local transfers must copy the original.');
    }
    final dir = await Directory.systemTemp.createTemp('r2-transfer-');
    job['stage'] = p.basename(dir.path);
    return StoreTransfer._(dir);
  }

  static StoreTransfer? resume(Json job) {
    final name = job['stage'];
    if (name == null) return null;
    if (name is! String ||
        !RegExp(r'^r2-transfer-[a-zA-Z0-9_-]+$').hasMatch(name)) {
      throw EngineError('Invalid temporary transfer folder.');
    }
    return StoreTransfer._(Directory(p.join(Directory.systemTemp.path, name)));
  }

  Future<void> prepare(Json job) async {
    if (job['from'] == null) {
      await _copy(job['source'], payload, job['directory']);
    } else if (await _exists(job['target'])) {
      throw EngineError('Choose a destination without an existing item.');
    }
  }

  Future<void> publish(Json job) async {
    if (job['to'] != null) return;
    final String target = job['target'];
    // Publish only complete transfers. RENAME_EXCL also protects files created
    // between the picker closing and the remote download finishing.
    if (_renameExclusive(payload, target)) return;
    if (await _exists(target)) {
      throw EngineError(
        'The destination already exists. Choose another folder.',
      );
    }
    // A rename across volumes cannot succeed. Copy beside the destination
    // before the final exclusive rename, without exposing partial contents.
    final temp = await Directory(p.dirname(target)).createTemp('.r2-download-');
    try {
      final copy = p.join(temp.path, 'payload');
      await _copy(payload, copy, job['directory']);
      if (!_renameExclusive(copy, target)) {
        throw EngineError(
          'Could not save the download. Select a new destination.',
        );
      }
    } finally {
      await _remove(temp);
    }
  }

  Future<void> discard(Json job) async {
    if (await _remove(folder)) job.remove('stage');
  }

  static Future<bool> _remove(Directory dir) async {
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
      return true;
    } on FileSystemException {
      // Never turn a published download into a failed transfer on cleanup.
      return false;
    }
  }

  static Future<bool> _exists(String path) async =>
      await FileSystemEntity.type(path, followLinks: false) !=
      FileSystemEntityType.notFound;

  static Future<void> _copy(
    String source,
    String target,
    bool directory,
  ) async {
    final type = await FileSystemEntity.type(source, followLinks: false);
    if (!directory && type == FileSystemEntityType.file) {
      final file = File(source);
      final copy = await file.copy(target);
      await copy.setLastModified(await file.lastModified());
      return;
    }
    if (!directory || type != FileSystemEntityType.directory) {
      throw EngineError(
        'Select a regular file or folder without symbolic links.',
      );
    }
    if (p.isWithin(source, target)) {
      throw EngineError('A folder cannot be copied inside itself.');
    }
    await Directory(target).create();
    await for (final entry in Directory(source).list(followLinks: false)) {
      await _copy(
        entry.path,
        p.join(target, p.basename(entry.path)),
        entry is Directory,
      );
    }
  }

  static final _rename = DynamicLibrary.process()
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Uint32),
        int Function(Pointer<Utf8>, Pointer<Utf8>, int)
      >('renamex_np');

  static bool _renameExclusive(String from, String to) => using((arena) {
    const renameExcl = 0x00000004; // Darwin sys/stdio.h
    return _rename(
          from.toNativeUtf8(allocator: arena),
          to.toNativeUtf8(allocator: arena),
          renameExcl,
        ) ==
        0;
  });
}
