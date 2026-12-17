import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart'
    show
        HitTestResult,
        ImmediateMultiDragGestureRecognizer,
        GestureMultiDragStartCallback,
        PointerDeviceKind;
import 'package:flutter/rendering.dart' show RenderMetaData;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' hide Provider;
import 'package:launch_at_startup/launch_at_startup.dart';
import 'package:media_kit/media_kit.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:r2drive_core/r2drive_core.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';

import 'dialogs.dart';
import 'drivers.dart';
import 'edition.dart';
import 'engine.dart';
import 'jobs.dart';
import 'preview.dart';
import 'theme.dart';
import 'vault.dart';
import 'sync.dart';

part 'browser.dart';
part 'drops.dart';
part 'adaptive.dart';
part 'workspace.dart';

final brightnessMode = NotifierProvider<Mode, ThemeMode>(Mode.new);

class Mode extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ThemeMode.system;
  void choose(ThemeMode value) => state = value;
}

final paletteChoice = NotifierProvider<PaletteChoice, Map<String, String>>(
  PaletteChoice.new,
);

class PaletteChoice extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => {};
  void load(Map<String, String> value) => state = value;
  void choose(Style style, String value) =>
      state = {...state, style.name: value};
}

final appearance = NotifierProvider<Appearance, Style>(Appearance.new);

class Appearance extends Notifier<Style> {
  @override
  Style build() => Style.shad;
  void choose(Style value) => state = value;
}

const providers = {
  Provider.r2: ('Cloudflare R2', Icons.cloud_outlined),
  Provider.aws: ('Amazon S3', Icons.inventory_2_outlined),
  Provider.s3: ('S3 compatible', Icons.storage_outlined),
  Provider.sftp: ('SFTP', Icons.dns_outlined),
};

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isMacOS) {
    LicenseRegistry.addLicense(() async* {
      final resources = p.join(
        p.dirname(p.dirname(Platform.resolvedExecutable)),
        'Resources',
      );
      for (final (name, filename) in const [
        ('r2Drive', 'LICENSE'),
        ('Native media and PDF libraries', 'Native-Notices.txt'),
      ]) {
        final file = File(p.join(resources, filename));
        if (await file.exists()) {
          yield LicenseEntryWithLineBreaks([name], await file.readAsString());
        }
      }
    });
  }
  await windowManager.ensureInitialized();
  await windowManager.setMinimumSize(const Size(320, 320));
  final display =
      WidgetsBinding.instance.platformDispatcher.views.first.display;
  final screen = display.size / display.devicePixelRatio;
  await windowManager.setSize(
    Size(
      (screen.width - 48).clamp(320, 1120),
      (screen.height - 96).clamp(320, 740),
    ),
  );
  await windowManager.setTitle('r2Drive');
  launchAtStartup.setup(
    appName: 'r2Drive',
    appPath: Platform.resolvedExecutable,
  );
  MediaKit.ensureInitialized();
  runApp(const ProviderScope(child: DriveApp()));
}

class DriveApp extends ConsumerWidget {
  const DriveApp({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final look = ref.watch(appearance);
    final palette = ref.watch(paletteChoice)[look.name];
    return MaterialApp(
      title: 'r2Drive',
      debugShowCheckedModeBanner: false,
      theme: look.theme(Brightness.light, palette),
      darkTheme: look.theme(Brightness.dark, palette),
      themeMode: ref.watch(brightnessMode),
      home: const Home(),
    );
  }
}

class Home extends ConsumerStatefulWidget {
  final (Vault, Engine)? services;
  const Home({super.key, this.services});
  @override
  ConsumerState<Home> createState() => _HomeState();
}

class _HomeState extends ConsumerState<Home> with WindowListener, TrayListener {
  late final Vault vault;
  late final Engine engine;
  late final Transfers queue;
  late final RandomAccessFile lock;
  final drives = <Connection>[];
  final tabs = <Connection>[];
  final paths = <String, String>{};
  (List<Json>, String, String, bool)? sortedFor;
  List<Json> sorted = [];
  final selected = <Json>{};
  final scaffold = GlobalKey<ScaffoldState>();
  bool showFilter = false;
  final search = TextEditingController();
  final searchFocus = FocusNode();
  final thumbs = <String, Future<Uint8List>>{};
  final settings = <String, dynamic>{};
  final history = <(Connection, String)>[];
  final forward = <(Connection, String)>[];
  final bookmarks = <String>[];
  Connection? current, cut;
  List<Json> clipboard = [];
  bool moving = false;
  List<Json> items = [];
  bool initialized = false,
      loading = false,
      grid = false,
      ascending = true,
      transfers = false,
      recursive = false;
  String? startupError, error;
  String sort = 'Name';
  int generation = 0;
  _Destination? hover;
  bool refreshingVolume = false;
  Timer? timer;
  final stats = <String, Json>{};
  bool checking = false;
  String get path => paths[current?.id] ?? '';
  bool get mountedDrive => engine.mounts.containsKey(current?.id);
  final changing = <String>{};
  bool offline(Connection c) => engine.disconnected.contains(c.id);
  bool get connected => current != null && !offline(current!);
  bool get editable =>
      connected &&
      !current!.readOnly &&
      !engine.busy.contains(current!.id) &&
      !changing.contains(current!.id);
  Style get style => ref.read(appearance);
  ColorScheme get colors => Theme.of(context).colorScheme;
  @override
  void initState() {
    super.initState();
    searchFocus.addListener(repaint);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      boot();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    searchFocus.dispose();
    search.dispose();
    if (initialized) queue.dispose();
    super.dispose();
  }

  void repaint() {
    if (mounted) setState(() {});
  }

  Future<void> boot() async {
    try {
      final services = widget.services;
      if (services != null) {
        vault = services.$1;
        engine = services.$2;
      } else {
        final dir = await getApplicationSupportDirectory();
        lock = await File(p.join(dir.path, 'running.lock'))
            .open(mode: FileMode.append);
        await lock.lock(FileLock.exclusive);
        vault = await Vault.open(dir);
        engine = Engine(dir);
      }
      drives.addAll(
        ((vault.read('connections') ?? []) as List).map(
          (d) => Connection.from(d),
        ),
      );
      settings.addAll(vault.read('settings') ?? {});
      if (!macStore && services == null && Platform.isMacOS) {
        await adoptLocalProfile();
      }
      engine.disconnected.addAll(
        (settings['disconnected'] as List? ?? []).cast<String>(),
      );
      ref
          .read(paletteChoice.notifier)
          .load(Map<String, String>.from(settings['palettes'] ?? {}));
      if (services == null) {
        await engine.start(previous: vault.read('engine'), drives: drives);
        engine.disconnected.removeAll(engine.mounts.keys);
        vault.save('engine', engine.recoveryRecord);
      }
      ref
          .read(brightnessMode.notifier)
          .choose(ThemeMode.values.byName(settings['mode'] ?? 'system'));
      bookmarks.addAll((vault.read('bookmarks') ?? []).cast<String>());
      ref
          .read(appearance.notifier)
          .choose(Style.values.byName(settings['style'] ?? 'shad'));

      if (settings["rate"] != null) {
        await engine.call("core/bwlimit", {"rate": settings["rate"]});
      }
      queue = Transfers(engine, vault, drives, () {
        thumbs.clear();
        navigate(path, remember: false);
      })..addListener(repaint);
      if (services == null) {
        await trayManager.setIcon(
          Platform.isWindows ? 'assets/drive.ico' : 'assets/drive.png',
        );
        await buildTray();
        trayManager.addListener(this);
        windowManager.addListener(this);
        await windowManager.setPreventClose(true);
        const MethodChannel('r2drive/lifecycle')
            .setMethodCallHandler((call) async {
              if (call.method == 'quit') await quit();
            });
        timer = Timer.periodic(const Duration(seconds: 1), (_) {
          queue.tick();
          checkMounts();
        });
      }
      initialized = true;
      repaint();
      if (engine.resumed) message('Reconnected to the running storage engine.');
      for (final c in drives.toList()) {
        if (macStore) break;
        if (offline(c)) continue;
        if (engine.mounts.containsKey(c.id)) continue;
        if (settings[c.id]?['auto'] == true ||
            settings[c.id]?['active'] == true) {
          await guard(() => mount(c, settings[c.id]));
        }
      }
      if (drives.isNotEmpty && current == null) open(drives.first);
    } catch (e) {
      startupError = e is EngineError
          ? e.message
          : e is FileSystemException
          ? 'Check that rclone is installed and only one instance of r2Drive is running.'
          : 'Could not open local storage or the system tray (${e.runtimeType}). Check Keychain access and restart.';
      repaint();
    }
  }

  Future<void> guard(Future<void> Function() work) async {
    try {
      await work();
    } catch (e) {
      message(
        e is FormatException
            ? e.message
            : e is EngineError
            ? e.message
            : 'Operation failed (${e.runtimeType}). Check the selected file and connection.',
      );
    }
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> buildTray() async {
    final active = queue.jobs.where(queue.active).length;
    final failed = queue.jobs
        .where((j) => j['state'] == 'Failed' || j['state'] == 'Interrupted')
        .length;
    await trayManager.setContextMenu(
      Menu(
        items: [
          MenuItem(key: 'show', label: 'Open r2Drive'),
          MenuItem(
            key: 'transfers',
            label: 'Transfers  ·  $active active  ·  $failed need attention',
          ),
          if (drives.isNotEmpty) MenuItem.separator(),
          for (final c in drives) ...[
            MenuItem(
              key: 'toggle/${c.id}',
              label: '${offline(c) ? "Connect" : "Disconnect"} ${c.name}',
            ),
            if (engine.mounts.containsKey(c.id)) ...[
              MenuItem(key: 'open/${c.id}', label: 'Open ${c.name}'),
              MenuItem(
                key: 'eject/${c.id}',
                label: 'Eject ${c.name}  ·  ${volumeSummary(c)}',
              ),
            ] else if (!macStore && !offline(c))
              MenuItem(key: 'mount/${c.id}', label: 'Mount ${c.name}'),
          ],
          MenuItem.separator(),
          MenuItem(key: 'quit', label: 'Quit safely'),
        ],
      ),
    );
  }

  String volumeSummary(Connection c) {
    final disk = stats[c.id]?['diskCache'];
    if (disk == null) return 'Checking writes';
    if (disk['outOfSpace'] == true) return 'Disk full';
    if (disk['erroredFiles'] > 0) return '${disk["erroredFiles"]} failed';
    final pending = disk['uploadsQueued'] + disk['uploadsInProgress'];
    return pending == 0 ? 'No pending writes' : '$pending pending';
  }

  @override
  void onWindowClose() => windowManager.hide();
  @override
  void onTrayIconMouseDown() => restore();
  @override
  void onTrayIconRightMouseDown() => guard(() async {
    await buildTray();
    await trayManager.popUpContextMenu();
  });
  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final parts = menuItem.key?.split('/');
    if (parts?.length == 2) {
      final c = drives.where((d) => d.id == parts!.last).firstOrNull;
      if (c == null) return;
      if (parts!.first == 'toggle') {
        restore();
        toggleConnection(c);
      } else if (parts.first == 'open' && engine.mounts.containsKey(c.id)) {
        reveal(c);
      } else {
        guard(() async {
          await restore();
          if ((parts.first == 'eject') == engine.mounts.containsKey(c.id)) {
            activateMount(c);
          }
        });
      }
      return;
    }
    if (menuItem.key == 'quit') {
      quit();
      return;
    }
    if (menuItem.key == 'transfers') setState(() => transfers = true);
    restore();
  }

  Future<void> restore() async {
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> quit() => guard(() async {
    await restore();
    if (!engine.alive) {
      if (!mounted ||
          !await confirm(
            context,
            'Engine disconnected',
            'The engine stopped unexpectedly. Cached writes will be retained. Close files before restarting r2Drive.',
            'Quit',
          )) {
        return;
      }
      timer?.cancel();
      vault.close();
      await lock.close();
      await trayManager.destroy();
      exit(0);
    }
    if (queue.jobs.any(queue.active)) {
      throw EngineError('Finish or cancel transfers first.');
    }
    for (final c in drives.where((c) => engine.mounts.containsKey(c.id))) {
      await eject(c);
    }
    await engine.close();
    timer?.cancel();
    vault.remove('engine');
    vault.close();
    await lock.close();
    await trayManager.destroy();
    exit(0);
  });
  void persist() {
    settings['disconnected'] = engine.disconnected.toList();
    vault.save('connections', [
      for (final c in drives)
        if (!c.sample) c.json,
    ]);
    vault.save('settings', settings);
    vault.save('bookmarks', bookmarks);
    repaint();
  }

  // A one-time, local-only handoff containing just the bucket and profile name.
  Future<void> adoptLocalProfile() async {
    final pending = File(p.join(engine.state.path, 'pending-r2.json'));
    if (!await pending.exists()) return;
    final data = jsonDecode(await pending.readAsString());
    final c = Connection(
      id: newId(),
      provider: Provider.r2,
      name: 'Cloudflare R2',
      host: data['host'],
      bucket: data['bucket'],
      localProfile: data['profile'],
      readOnly: true,
      access: '',
      secret: '',
    );
    if (!drives.any(
      (d) => d.linked && d.host == c.host && d.bucket == c.bucket,
    )) {
      drives.insert(0, c);
      vault.save('connections', drives.map((d) => d.json).toList());
    }
    await pending.delete();
  }

  Future<void> toggleConnection(Connection c) => guard(() async {
    if (!changing.add(c.id)) return;
    repaint();
    try {
      if (queue.busy(c) ||
          engine.busy.contains(c.id) ||
          (current == c && loading)) {
        throw EngineError(
          'Wait for current drive operations to finish before disconnecting.',
        );
      }
      if (offline(c)) {
        engine.disconnected.remove(c.id);
        try {
          await engine.connect(c);
          final rows = await engine.list(c, '');
          if (current == c) {
            generation++;
            paths[c.id] = '';
            search.clear();
            recursive = false;
            items = rows;
            error = null;
          } else {
            open(c);
          }
        } catch (_) {
          engine.disconnected.add(c.id);
          await engine.forget(c);
          rethrow;
        }
      } else {
        if (engine.mounts.containsKey(c.id)) await eject(c);
        await engine.forget(c);
        engine.disconnected.add(c.id);
        if (cut == c) {
          cut = null;
          clipboard = [];
        }
        thumbs.removeWhere((key, _) => key.startsWith('${c.id}/'));
        if (current == c) {
          generation++;
          items = [];
          sorted = [];
          sortedFor = null;
          selected.clear();
          search.clear();
          error = null;
          loading = false;
        }
      }
      persist();
    } finally {
      changing.remove(c.id);
      repaint();
    }
  });

  Future<void> checkMounts() async {
    if (checking) return;
    checking = true;
    try {
      if (!engine.alive ||
          (timer!.tick % 5 == 0 && !await engine.checkAlive())) {
        if (error == null) {
          setState(
            () => error = 'The storage engine stopped. Restart to reconnect.',
          );
        }
        return;
      }
      for (final c
          in drives.where((c) => engine.mounts.containsKey(c.id)).toList()) {
        try {
          if (!queue.busy(c) &&
              timer!.tick % 5 == 0 &&
              await engine.reconcile(c)) {
            if (settings[c.id] != null) settings[c.id]['active'] = false;
            stats.remove(c.id);
            persist();
            message('${c.name} has been ejected.');
            continue;
          }
          stats[c.id] = await engine.status(c);
          if (current == c && timer!.tick % 4 == 0) {
            unawaited(refreshVolume(c));
          }
        } catch (_) {
          stats.remove(c.id);
        }
        repaint();
      }
    } finally {
      checking = false;
    }
  }

  // Poll only the visible directory. Keep selections and the list's scroll
  // position when a file is created by Finder or Explorer.
  Future<void> refreshVolume(Connection c) async {
    if (loading ||
        refreshingVolume ||
        recursive ||
        fullQueue ||
        !mounted ||
        !mountedDrive ||
        queue.busy(c) ||
        hover != null ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    final token = generation;
    refreshingVolume = true;
    try {
      final rows = await engine.list(c, path);
      if (!mounted || token != generation || !mountedDrive || hover != null) {
        return;
      }
      final old = {for (final row in items) row['Path']: row};
      if (items.length == rows.length &&
          rows.every((row) {
            final prior = old[row['Path']];
            return prior != null &&
                prior['ModTime'] == row['ModTime'] &&
                prior['Size'] == row['Size'] &&
                prior['IsDir'] == row['IsDir'];
          })) {
        return;
      }
      final keep = selected.map((row) => row['Path']).toSet();
      items = rows;
      selected
        ..clear()
        ..addAll(rows.where((r) => keep.contains(r['Path'])));
      error = null;
      repaint();
    } on Exception {
      // A failed background refresh must not clear the current selection.
    } finally {
      refreshingVolume = false;
    }
  }

  Future<void> mount(Connection c, Json opts) async {
    if (queue.busy(c)) throw EngineError('Finish transfers before mounting.');
    settings[c.id] = {...opts, 'active': settings[c.id]?['active'] ?? false};
    persist();
    await engine.mount(
      c,
      opts['point'],
      fskit: opts['fskit'],
      webdav: opts['webdav'] ?? false,
      gib: opts['limit'],
      network: opts['network'],
    );
    settings[c.id] = {...opts, 'active': true};
    persist();
    if (current == c) await navigate(path, remember: false);
  }

  Future<void> eject(Connection c) async {
    if (queue.busy(c)) throw EngineError('Finish transfers before ejecting.');
    await engine.eject(c);
    if (settings[c.id] != null) settings[c.id]['active'] = false;
    stats.remove(c.id);
    persist();
  }

  void activateMount(Connection c) => guard(() async {
    if (offline(c) || changing.contains(c.id)) return;
    if (engine.mounts.containsKey(c.id)) {
      await eject(c);
      if (current == c) await navigate(path, remember: false);
      return;
    }
    final options = await mountSettings(context, c, settings[c.id] ?? {});
    if (options != null) await mount(c, options);
  });
  void changeAccess(Connection c) => guard(() async {
    if (c.sample || macStore && c.linked || !changing.add(c.id)) return;
    repaint();
    try {
      if (engine.mounts.containsKey(c.id) ||
          engine.busy.contains(c.id) ||
          queue.busy(c) ||
          (current == c && loading)) {
        throw EngineError(
          'Finish transfers and eject the drive before changing access.',
        );
      }
      if (c.readOnly &&
          !await confirm(
            context,
            'Allow changes to ${c.name}?',
            'r2Drive and apps using its mounted volume will be able to create, replace, move and delete files in ${c.bucket.isEmpty ? c.name : c.bucket}. Your provider must also allow writes. This setting is saved on this computer.',
            'Enable writes',
          )) {
        return;
      }
      final replacement = Connection.from({...c.json, 'readOnly': !c.readOnly});
      await engine.forget(c);
      drives[drives.indexOf(c)] = replacement;
      final tab = tabs.indexOf(c);
      if (tab >= 0) tabs[tab] = replacement;
      for (final entries in [history, forward]) {
        for (var i = 0; i < entries.length; i++) {
          if (entries[i].$1 == c) entries[i] = (replacement, entries[i].$2);
        }
      }
      if (cut == c) {
        cut = null;
        clipboard = [];
      }
      if (current == c) current = replacement;
      persist();
      if (current == replacement) await navigate(path, remember: false);
    } finally {
      changing.remove(c.id);
      repaint();
    }
  });

  void openSample() {
    if (!macStore) return;
    const sample = Connection.sample();
    if (!drives.contains(sample)) drives.add(sample);
    engine.disconnected.remove(sample.id);
    open(sample);
  }

  void add(Provider provider, {Connection? imported}) => guard(() async {
    final c = await showDialog<Connection>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ConnectDialog(engine, provider, imported: imported),
    );
    if (c != null) {
      drives.add(c);
      persist();
      open(c);
    }
  });
  void share(Connection c) => guard(() async {
    if (!c.shareable) throw EngineError('This drive stays on this Mac.');
    if (!await confirm(
          context,
          'Share ${c.name}?',
          'Anyone with this file and passphrase can extract the provider key. Share only a dedicated, limited key. Revoke access at the provider.',
          'Export key',
        ) ||
        !mounted) {
      return;
    }
    final password = await prompt(
      context,
      'Encryption passphrase',
      secret: true,
    );
    if (password == null) return;
    final content = await portable(password, value: c.json);
    final dest = await getSaveLocation(suggestedName: '${c.name}.r2drive');
    if (dest != null) {
      await File(dest.path).writeAsString(content, flush: true);
      message('Connection exported. Send the passphrase separately.');
    }
  });
  void importFile() => guard(() async {
    final file = await openFile();
    if (file == null) return;
    if (await file.length() > 131072) {
      throw const FormatException('Connection file too large.');
    }
    if (!mounted) return;
    final password = await prompt(context, 'Unlock connection', secret: true);
    if (password == null) return;
    final c = Connection.from(
      jsonDecode(await portable(password, encoded: await file.readAsString())),
      imported: true,
    );
    add(c.provider, imported: c);
  });
  void forget(Connection c) => guard(() async {
    if (queue.busy(c) ||
        changing.contains(c.id) ||
        engine.mounts.containsKey(c.id) ||
        settings[c.id]?['active'] == true) {
      throw EngineError('Eject this drive and finish transfers first.');
    }
    if (!await confirm(
      context,
      'Remove ${c.name}?',
      c.sample
          ? 'Reopen it anytime from Add drive.'
          : 'This removes local credentials. Remote files are untouched.',
      c.sample ? 'Close' : 'Remove',
    )) {
      return;
    }
    await engine.forget(c);
    engine.disconnected.remove(c.id);
    drives.remove(c);
    tabs.remove(c);
    settings.remove(c.id);
    bookmarks.removeWhere((b) => b.startsWith('${c.id}/'));
    history.removeWhere((h) => h.$1 == c);
    forward.removeWhere((h) => h.$1 == c);
    if (cut == c) {
      clipboard = [];
      cut = null;
    }
    if (current == c) current = null;
    persist();
    if (current == null && drives.isNotEmpty) open(drives.first);
  });
  void open(Connection c, [String? folder]) {
    scaffold.currentState?.closeDrawer();
    if (fullQueue) transfers = false;
    showFilter = false;
    if (current != null && current != c) {
      history.add((current!, path));
      forward.clear();
    }
    if (current != c) {
      search.clear();
      recursive = false;
    }
    current = c;
    if (!tabs.contains(c)) tabs.add(c);
    navigate(folder ?? path, remember: false);
  }

  void back(bool previous) {
    final from = previous ? history : forward;
    if (from.isEmpty || current == null) return;
    (previous ? forward : history).add((current!, path));
    final target = from.removeLast();
    current = target.$1;
    if (!tabs.contains(current)) tabs.add(current!);
    navigate(target.$2, remember: false);
  }

  Future<void> navigate(String next, {bool remember = true}) async {
    final c = current;
    if (c == null) return;
    if (offline(c)) {
      generation++;
      items = [];
      selected.clear();
      error = null;
      loading = false;
      repaint();
      return;
    }
    if (remember && next != path) {
      history.add((c, path));
      forward.clear();
      search.clear();
      recursive = false;
    }
    if (thumbs.length > 32) thumbs.clear();
    final token = ++generation;
    paths[c.id] = next;
    setState(() {
      error = null;
      loading = true;
      items = [];
      selected.clear();
    });
    try {
      final result = await engine.list(c, next, recursive: recursive);
      if (token == generation) items = result;
    } catch (e) {
      if (token == generation) {
        error = e is EngineError
            ? e.message
            : 'Unable to list folder. Check connectivity and retry.';
      }
    } finally {
      if (token == generation) {
        loading = false;
        repaint();
      }
    }
  }

  void upload(List<String> files, _Destination dest) => guard(() async {
    final (drive, folder) = dest;
    final problem = dropProblem(drive);
    if (problem != null) throw EngineError(problem);
    final batch = await queue.uploads(files, drive, folder);
    if (!mounted) return;
    if (dropProblem(drive) != null) {
      throw EngineError('Drive access changed. Try the drop again.');
    }
    queue.enqueue(batch);
    scaffold.currentState?.closeDrawer();
    transfers = true;
    repaint();
  });
  void download({Connection? drive, Json? item}) => guard(() async {
    final c = drive ?? current!;
    final files = item == null ? selected.toList() : [item];
    final folder = await getDirectoryPath();
    if (folder == null) return;
    final batch = <TransferRequest>[];
    for (final f in files) {
      final name = component(f['Name']);
      final dest = p.join(folder, name);
      if (await FileSystemEntity.type(dest, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw EngineError('Choose a destination without an existing $name.');
      }
      batch.add(
        TransferRequest(c, f['Path'], null, dest, directory: f['IsDir']),
      );
    }
    queue.enqueue(batch);
    setState(() => transfers = true);
  });
  void action(String op) => guard(() async {
    final c = current!;
    final list = selected.toList();
    final f = list.firstOrNull;
    switch (op) {
      case 'Copy':
      case 'Move':
        cut = c;
        clipboard = list;
        moving = op == 'Move';
        repaint();
      case 'Paste':
        queue.enqueue([
          for (final item in clipboard)
            TransferRequest(
              cut,
              item['Path'],
              c,
              child(path, item['Name']),
              directory: item['IsDir'],
              move: moving,
            ),
        ]);
        if (moving) clipboard = [];
        setState(() => transfers = true);
      case 'Download':
        download();
      case 'New folder':
        final name = await prompt(context, 'New folder');
        if (name == null) return;
        await engine.change(c, 'mkdir', child(path, name));
        await navigate(path);
      case 'Duplicate':
      case 'Rename':
        final name = await prompt(
          context,
          op,
          value: op == 'Duplicate' ? 'Copy of ${f!["Name"]}' : f!['Name'],
        );
        if (name == null) return;
        queue.enqueue([
          TransferRequest(
            c,
            f['Path'],
            c,
            child(parent(f['Path']), name),
            move: op == "Rename",
            directory: f['IsDir'],
          ),
        ]);
        setState(() => transfers = true);
      case 'Delete':
        if (!await confirm(
          context,
          'Delete ${list.length} items?',
          'This permanently deletes remote files. Only empty folders can be removed.',
          'Delete',
        )) {
          return;
        }
        try {
          for (final item in list) {
            await engine.change(
              c,
              item['IsDir'] ? 'rmdir' : 'deletefile',
              item['Path'],
            );
          }
        } finally {
          await navigate(path);
        }
      case 'Link':
        final url = await engine.link(c, f!['Path']);
        await Clipboard.setData(ClipboardData(text: url));
        message('Signed link copied. Requested lifetime is one hour.');
      case 'Details':
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(f!['Name']),
            content: SelectableText(
              const JsonEncoder.withIndent('  ').convert(f),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
            ],
          ),
        );
    }
  });
  void preview(Json item) {
    if (item['IsDir']) {
      navigate(item['Path']);
      return;
    }
    final drive = current!;
    final rows = visible;
    void select(Json row) {
      selected
        ..clear()
        ..add(row);
      repaint();
    }

    select(item);
    showDialog<void>(
      context: context,
      builder: (_) => Preview(
        engine: engine,
        drive: drive,
        rows: rows,
        initial: item,
        onChanged: select,
        onDownload: (row) => download(drive: drive, item: row),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!initialized) {
      return Scaffold(
        body: Center(
          child: startupError == null
              ? const CircularProgressIndicator()
              : Text(startupError!),
        ),
      );
    }
    ref.watch(appearance);
    ref.watch(paletteChoice);
    return desktop();
  }
}
