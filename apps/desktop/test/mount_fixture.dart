import 'package:r2drive/engine.dart';
import 'package:r2drive_core/r2drive_core.dart';

/// The remote may expose the payload before the last upload completes.
/// macOS may also enqueue a separate metadata file after the main write.
Future<void> waitForWriteback(Engine engine, Connection drive) async {
  var idle = false;
  for (var attempt = 0; attempt < 120; attempt++) {
    final stats = await engine.status(drive);
    final disk = stats['diskCache'];
    if (disk == null ||
        disk['erroredFiles'] != 0 ||
        disk['outOfSpace'] == true) {
      throw StateError('Mounted fixture cache failed');
    }
    final ready =
        stats['inUse'] == 1 &&
        disk['uploadsQueued'] == 0 &&
        disk['uploadsInProgress'] == 0;
    if (ready && idle) return;
    idle = ready;
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  throw StateError('Mounted fixture did not finish write-back');
}
