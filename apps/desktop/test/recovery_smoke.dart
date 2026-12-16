import 'dart:convert';
import 'dart:io';

import 'package:r2drive_core/r2drive_core.dart';

/// Kill only the disposable VFS server. Never interrupt an OS-mounted volume.
Future<void> main() async {
  final d = await Directory.systemTemp.createTemp('vfs-recovery-');
  final backing = await Directory('${d.path}/store').create();
  final key = newId();
  final content = List.generate(512 * 1024, (i) => i % 251);
  final target = File('${backing.path}/queued.bin');
  Process? process;
  Future<Uri> start(String delay) async {
    final child = await Process.start(
      'rclone',
      [
        'serve',
        'webdav',
        backing.path,
        '--addr',
        '127.0.0.1:0',
        '--config=',
        '--cache-dir',
        '${d.path}/cache',
        '--vfs-cache-mode',
        'full',
        '--vfs-write-back',
        delay,
      ],
      environment: {'RCLONE_USER': 'fixture', 'RCLONE_PASS': key},
    );
    process = child;
    final line = await child.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .firstWhere((s) => s.contains('http://127.0.0.1:'))
        .timeout(const Duration(seconds: 10));
    return Uri.parse(
      RegExp(r'http://127\.0\.0\.1:\d+').firstMatch(line)!.group(0)!,
    );
  }

  try {
    final uri = await start('2m');
    final client = HttpClient()..findProxy = ((_) => 'DIRECT');
    try {
      final req = await client.putUrl(uri.resolve('/queued.bin'));
      req.headers.set(
        'Authorization',
        'Basic ${base64Encode(utf8.encode("fixture:$key"))}',
      );
      req.contentLength = content.length;
      req.add(content);
      final response = await req.close();
      await response.drain<void>();
      if (response.statusCode >= 300 || target.existsSync()) {
        throw StateError('Expected a cached write');
      }
    } finally {
      client.close(force: true);
    }
    process!.kill(ProcessSignal.sigkill);
    await process!.exitCode;
    await start('1s');
    for (var i = 0; i < 50; i++) {
      if (target.existsSync() && await target.length() == content.length) break;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final bytes = await target.readAsBytes();
    if (bytes.length != content.length ||
        bytes.asMap().entries.any((e) => e.value != content[e.key])) {
      throw StateError('Recovery mismatch');
    }
    stdout.writeln('Unflushed write recovered after VFS restart');
  } finally {
    process?.kill();
    await process?.exitCode;
    await d.delete(recursive: true);
  }
}
