import 'dart:ffi';
import 'dart:io';

import 'package:path/path.dart' as p;

List<String> freeLetters(int occupied) => [
  for (final letter in 'RSTUVWXYZQPONMLKJIHGFED'.codeUnits)
    if (occupied & (1 << (letter - 65)) == 0) '${String.fromCharCode(letter)}:',
];

List<String> driveLetters() {
  if (!Platform.isWindows) return const [];
  final getDrives = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Uint32 Function(), int Function()>('GetLogicalDrives');
  final mask = getDrives();
  return mask == 0 ? const [] : freeLetters(mask);
}

Future<void> waitForLetter(
  String point,
  List<String> Function() available,
) async {
  for (var attempt = 0; attempt < 80; attempt++) {
    if (available().contains(point)) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

bool get driverDetected {
  if (Platform.isMacOS) {
    return Directory('/Library/Filesystems/macfuse.fs').existsSync();
  }
  return ['ProgramFiles(x86)', 'ProgramFiles'].any((key) {
    final root = Platform.environment[key];
    return root != null &&
        Directory(p.join(root, 'WinFsp', 'bin')).existsSync();
  });
}
