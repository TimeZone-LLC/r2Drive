part of 'main.dart';

extension _Browser on _HomeState {
  Widget icon(IconData data, String title, VoidCallback? action) => IconButton(
    style: compact
        ? IconButton.styleFrom(
            minimumSize: const Size.square(48),
            visualDensity: VisualDensity.standard,
          )
        : null,
    icon: Icon(data, size: 19),
    tooltip: title,
    onPressed: action,
  );
  Widget popup(
    Map<String, VoidCallback> commands, {
    Widget? child,
    String label = 'More actions',
  }) => PopupMenuButton<String>(
    tooltip: label,
    onSelected: (key) => commands[key]!(),
    itemBuilder: (_) => commands.keys
        .map((s) => PopupMenuItem(value: s, child: Text(s)))
        .toList(),
    child: compact && child == null
        ? const SizedBox.square(
            dimension: 48,
            child: Icon(Icons.more_vert, size: 20),
          )
        : child,
  );
  Map<String, VoidCallback> get addMenu => {
    if (macStore) 'Open sample drive': openSample,
    for (final e in providers.entries) e.value.$1: () => add(e.key),
    'Import .r2drive': importFile,
  };
  Widget desktop() {
    final single = selected.length == 1;
    final shortcuts = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.f5): () => navigate(path),
      const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () =>
          back(true),
      const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): () =>
          back(false),
      if (!searchFocus.hasFocus && connected) ...{
        SingleActivator(
          LogicalKeyboardKey.keyA,
          meta: Platform.isMacOS,
          control: Platform.isWindows,
        ): () {
          selected.addAll(visible);
          repaint();
        },
        if (single)
          const SingleActivator(LogicalKeyboardKey.enter): () =>
              preview(selected.single),
        if (single)
          const SingleActivator(LogicalKeyboardKey.space): () =>
              preview(selected.single),
        if (single && editable)
          const SingleActivator(LogicalKeyboardKey.f2): () => action('Rename'),
        if (selected.isNotEmpty && editable)
          const SingleActivator(LogicalKeyboardKey.delete): () =>
              action('Delete'),
        if (selected.isNotEmpty && editable)
          SingleActivator(
            LogicalKeyboardKey.keyX,
            meta: Platform.isMacOS,
            control: Platform.isWindows,
          ): () =>
              action('Move'),
        if (editable)
          SingleActivator(
            LogicalKeyboardKey.keyN,
            shift: true,
            meta: Platform.isMacOS,
            control: Platform.isWindows,
          ): () =>
              action('New folder'),
        if (selected.isNotEmpty)
          SingleActivator(
            LogicalKeyboardKey.keyC,
            meta: Platform.isMacOS,
            control: Platform.isWindows,
          ): () =>
              action('Copy'),
        if (clipboard.isNotEmpty && editable)
          SingleActivator(
            LogicalKeyboardKey.keyV,
            meta: Platform.isMacOS,
            control: Platform.isWindows,
          ): () =>
              action('Paste'),
      },
    };
    return desktopDrops(
      CallbackShortcuts(
        bindings: shortcuts,
        child: Focus(
          autofocus: true,
          child: Scaffold(
            key: scaffold,
            drawer: compact ? navigationDrawer() : null,
            body: SafeArea(
              child: Row(
                children: [
                  if (!compact) ...[
                    SizedBox(
                      width: MediaQuery.sizeOf(context).width < 980 ? 215 : 242,
                      child: sidebar(),
                    ),
                    const VerticalDivider(width: 1),
                  ],
                  if (fullQueue)
                    Expanded(child: transferList())
                  else
                    Expanded(
                      child: Column(
                        children: [
                          if (compact) compactHeader(),
                          if (current == null)
                            Expanded(child: welcome())
                          else ...[
                            if (!compact && tabs.length > 1) tabBar(),
                            if (!compact) driveHeader(current!),
                            const Divider(),
                            if (!connected)
                              Expanded(
                                child: quietState(
                                  Icons.cloud_off_outlined,
                                  'Drive disconnected',
                                  'Your drive is saved. Choose Connect to browse its files again.',
                                ),
                              )
                            else ...[
                              if (compact) compactTools() else toolbar(),
                              if (!compact &&
                                  (editable ||
                                      selected.isNotEmpty ||
                                      clipboard.isNotEmpty))
                                commands(),
                              if (mountedDrive)
                                compact ? compactMount() : mountStatus(),
                              Expanded(
                                child: dropZone(current!, path, listing()),
                              ),
                            ],
                          ],
                          const Divider(),
                          if (transfers) transferList(),
                          if (!short && !narrow) footer(),
                        ],
                      ),
                    ),
                  if (inspect && !fullQueue) ...[
                    const VerticalDivider(width: 1),
                    inspector(),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void aboutDrive() => guard(() async {
    final package = await PackageInfo.fromPlatform();
    String version = 'unavailable';
    try {
      final result = await engine
          .call('core/version')
          .timeout(const Duration(seconds: 2));
      final match = RegExp(r'^v?\d+\.\d+\.\d+')
          .firstMatch('${result["version"]}');
      if (match != null) version = match[0]!;
    } catch (_) {
      // Support information is still useful when the engine is unavailable.
    }
    if (!mounted) return;
    final details = [
      'r2Drive ${package.version} (build ${package.buildNumber})',
      '${Abi.current()} · ${Platform.operatingSystemVersion}',
      'rclone $version',
      if (macStore)
        'Mac App Store edition'
      else ...[
        '${Platform.isWindows ? "WinFsp" : "macFUSE"} ${driverDetected ? "detected" : "not detected"}',
        if (Platform.isMacOS) 'Built-in WebDAV available',
      ],
    ].join('\n');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('About r2Drive'),
        content: SizedBox(width: 380, child: SelectableText(details)),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: details));
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) message('Copied support information.');
            },
            child: const Text('Copy details'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  });

  void preferences() => guard(() async {
    // A missing login item service must not block access to Settings.
    bool? login;
    try {
      login = await launchAtStartup.isEnabled();
    } on UnsupportedError {
      login = null;
    } on PlatformException {
      login = null;
    } on MissingPluginException {
      login = null;
    }
    final enabled = login;
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Settings'),
        children: [
          StatefulBuilder(
            builder: (ctx, update) => Column(
              children: [
                ListTile(
                  title: const Text('Parallel jobs'),
                  trailing: DropdownButton<int>(
                    value: queue.concurrency,
                    items: [
                      for (var i = 1; i <= 8; i++)
                        DropdownMenuItem(value: i, child: Text('$i')),
                    ],
                    onChanged: (v) => update(() => queue.configure(count: v)),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: DropdownButton<Collision>(
                    value: queue.collision,
                    isExpanded: true,
                    items: [
                      for (final opt in Collision.values)
                        DropdownMenuItem(value: opt, child: Text(opt.label)),
                    ],
                    onChanged: (v) async {
                      if (v == Collision.replace &&
                          !await confirm(
                            context,
                            'Replace files?',
                            'New copy and upload jobs can overwrite remote files, including entire folder trees. Moves always stop on conflicts.',
                            'Allow replacement',
                          )) {
                        return;
                      }
                      if (ctx.mounted) {
                        update(() => queue.configure(conflicts: v));
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
          if (enabled != null)
            SimpleDialogOption(
              onPressed: () async {
                Navigator.pop(ctx);
                await (enabled
                    ? launchAtStartup.disable()
                    : launchAtStartup.enable());
              },
              child: Text(
                enabled ? 'Disable launch at login' : 'Launch r2Drive at login',
              ),
            ),
          SimpleDialogOption(
            onPressed: () {
              Navigator.pop(ctx);
              guard(() async {
                final rate = await prompt(
                  context,
                  'Bandwidth limit',
                  hint: '10M or off',
                  value: settings['rate'] ?? 'off',
                );
                if (rate == null) return;
                await engine.call('core/bwlimit', {'rate': rate});
                settings['rate'] = rate;
                persist();
              });
            },
            child: Text('Bandwidth limit  ·  ${settings["rate"] ?? "off"}'),
          ),
          SimpleDialogOption(
            onPressed: () {
              Navigator.pop(ctx);
              importFile();
            },
            child: const Text('Import encrypted connection'),
          ),
          if (macStore || Platform.isMacOS)
            for (final (label, page) in const [
              ('Privacy policy', 'privacy'),
              ('Support', 'support'),
            ])
              SimpleDialogOption(
                onPressed: () {
                  Navigator.pop(ctx);
                  guard(() async {
                    final url = Uri.https(
                      'github.com',
                      '/TimeZone-LLC/r2Drive/blob/master/docs/$page.md',
                    );
                    if (!await launchUrl(
                      url,
                      mode: LaunchMode.externalApplication,
                    )) {
                      message(
                        'Could not open $label. Email support@arcane.art.',
                      );
                    }
                  });
                },
                child: Text(label),
              ),
          SimpleDialogOption(
            onPressed: () {
              Navigator.pop(ctx);
              aboutDrive();
            },
            child: const Text('About r2Drive'),
          ),
          SimpleDialogOption(
            onPressed: () {
              Navigator.pop(ctx);
              showLicensePage(context: context, applicationName: 'r2Drive');
            },
            child: const Text('Open-source licenses'),
          ),
        ],
      ),
    );
  });
  void reveal(Connection c) => guard(() async {
    await Process.start(Platform.isWindows ? 'explorer.exe' : '/usr/bin/open', [
      engine.mounts[c.id]!,
    ], mode: ProcessStartMode.detached);
  });
  Widget tabBar() => Container(
    height: 44,
    color: colors.surfaceContainerLow,
    child: Row(
      children: [
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final c in tabs)
                dropZone(
                  c,
                  paths[c.id] ?? '',
                  Material(
                    color: c == current
                        ? (style == Style.retro
                              ? colors.primary
                              : colors.surface)
                        : Colors.transparent,
                    child: InkWell(
                      onTap: () => open(c),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 14),
                        child: Row(
                          children: [
                            Text(
                              c.name,
                              style: TextStyle(
                                color: c == current && style == Style.retro
                                    ? colors.onPrimary
                                    : null,
                              ),
                            ),
                            if (tabs.length > 1)
                              icon(Icons.close, 'Close tab', () {
                                tabs.remove(c);
                                if (current == c) open(tabs.last);
                                repaint();
                              })
                            else
                              const SizedBox(width: 18),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        popup(
          addMenu,
          child: const Padding(
            padding: EdgeInsets.all(10),
            child: Icon(Icons.add, size: 18),
          ),
        ),
      ],
    ),
  );
  Widget toolbar() {
    final key = '${current!.id}/$path';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          icon(
            Icons.arrow_back,
            'Back',
            history.isEmpty ? null : () => back(true),
          ),
          icon(
            Icons.arrow_forward,
            'Forward',
            forward.isEmpty ? null : () => back(false),
          ),
          icon(
            Icons.arrow_upward,
            'Parent',
            path.isEmpty ? null : () => navigate(parent(path)),
          ),
          const SizedBox(height: 18, child: VerticalDivider(width: 18)),
          Expanded(
            child: SingleChildScrollView(
              reverse: path.isNotEmpty,
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  dropZone(
                    current!,
                    '',
                    TextButton(
                      onPressed: () => navigate(''),
                      child: const Text(
                        'All files',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  if (path.isNotEmpty)
                    for (final part in path.split('/').indexed) ...[
                      const Icon(Icons.chevron_right, size: 14),
                      dropZone(
                        current!,
                        path.split('/').take(part.$1 + 1).join('/'),
                        TextButton(
                          onPressed: () => navigate(
                            path.split('/').take(part.$1 + 1).join('/'),
                          ),
                          child: Text(part.$2),
                        ),
                      ),
                    ],
                ],
              ),
            ),
          ),
          icon(Icons.edit_outlined, 'Go to path', editPath),
          icon(
            bookmarks.contains(key) ? Icons.bookmark : Icons.bookmark_outline,
            'Bookmark',
            bookmark,
          ),
          icon(Icons.refresh, 'Refresh', () => navigate(path)),
          searchBox(),
          const SizedBox(width: 6),
          switchView(),
        ],
      ),
    );
  }

  Widget searchBox() => SizedBox(
    height: compact ? 44 : 36,
    width: compact
        ? null
        : MediaQuery.sizeOf(context).width > 1030
        ? 236
        : 166,
    child: TextField(
      focusNode: searchFocus,
      controller: search,
      style: const TextStyle(fontSize: 14),
      onChanged: (_) {
        selected.clear();
        repaint();
      },
      decoration: InputDecoration(
        hintText: recursive ? 'Search tree' : 'Search',
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
        prefixIcon: const Icon(Icons.search, size: 18),
        suffixIcon: search.text.isNotEmpty
            ? icon(Icons.close, "Clear filter", () {
                search.clear();
                selected.clear();
                repaint();
              })
            : icon(
                recursive ? Icons.account_tree : Icons.folder_outlined,
                'Toggle recursive listing',
                () async {
                  if (!recursive &&
                      !await confirm(
                        context,
                        'List all subfolders?',
                        'Large listings can incur provider fees.',
                        'List recursively',
                      )) {
                    return;
                  }
                  recursive = !recursive;
                  navigate(path);
                },
              ),
      ),
    ),
  );
  Widget switchView() => icon(
    grid ? Icons.view_list_outlined : Icons.grid_view_rounded,
    'Switch view',
    () {
      grid = !grid;
      repaint();
    },
  );
  Future<void> pickFiles() async {
    final target = (current!, path);
    final files = await openFiles();
    if (files.isNotEmpty && mounted) {
      upload(files.map((e) => e.path).toList(), target);
    }
  }

  Future<void> pickFolder() async {
    final target = (current!, path);
    final folder = await getDirectoryPath();
    if (folder != null && mounted) upload([folder], target);
  }

  List<String> get operations => [
    if (selected.isNotEmpty) ...[
      'Download',
      'Copy',
      if (editable) 'Move',
      if (selected.length == 1) ...[
        'Details',
        if (editable) ...['Duplicate', 'Rename'],
        if (!current!.ssh && current!.shareable && !selected.first['IsDir'])
          'Link',
      ],
      if (editable) 'Delete',
    ],
    if (editable && clipboard.isNotEmpty) 'Paste',
    if (editable) 'New folder',
  ];
  Widget commands() => Padding(
    padding: const EdgeInsets.fromLTRB(19, 0, 16, 10),
    child: Row(
      children: [
        if (editable) ...[
          FilledButton.icon(
            onPressed: pickFiles,
            icon: const Icon(Icons.upload_rounded, size: 18),
            label: const Text('Upload'),
          ),
          const SizedBox(width: 5),
          icon(Icons.drive_folder_upload_outlined, 'Upload folder', pickFolder),
          icon(
            Icons.create_new_folder_outlined,
            'New folder',
            () => action('New folder'),
          ),
          if (clipboard.isNotEmpty)
            icon(Icons.content_paste, 'Paste', () => action('Paste')),
        ],
        if (selected.isNotEmpty) ...[
          TextButton.icon(
            onPressed: download,
            icon: const Icon(Icons.download_rounded, size: 17),
            label: const Text('Download'),
          ),
          popup({for (final op in operations) op: () => action(op)}),
          const Spacer(),
          icon(Icons.close, 'Clear selection', () {
            selected.clear();
            repaint();
          }),
        ],
      ],
    ),
  );
  Widget mountStatus() {
    final disk = stats[current!.id]?['diskCache'];
    final pending = disk == null
        ? null
        : disk['uploadsQueued'] + disk['uploadsInProgress'];
    return Material(
      color: colors.secondaryContainer,
      child: ListTile(
        title: Text(
          disk == null
              ? 'Checking mount…'
              : '$pending pending writes   ·   ${disk["erroredFiles"]} failed   ·   ${bytes(disk["bytesUsed"])} cached',
        ),
        subtitle: Text(
          current!.readOnly ? 'This volume is mounted read only.' : 'Drop files here or in the volume. Wait for writes before ejecting.',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!current!.readOnly)
              icon(
                Icons.cloud_upload_outlined,
                'Sync now or retry pending writes',
                () => guard(() => engine.flush(current!)),
              ),
            TextButton(
              onPressed: () => reveal(current!),
              child: const Text('Open volume'),
            ),
          ],
        ),
      ),
    );
  }

  List<Json> get visible {
    final signature = (items, search.text, sort, ascending);
    if (signature == sortedFor) return sorted;
    sortedFor = signature;
    final filter = search.text.toLowerCase();
    final result = items
        .where((f) => f['Path'].toString().toLowerCase().contains(filter))
        .toList();
    result.sort((a, b) {
      if (a['IsDir'] != b['IsDir']) return a['IsDir'] ? -1 : 1;
      final int order = sort == 'Size'
          ? a[sort].compareTo(b[sort])
          : a[sort].toString().toLowerCase().compareTo(
              b[sort].toString().toLowerCase(),
            );
      return ascending ? order : -order;
    });
    return sorted = result;
  }

  Future<Uint8List> thumbnail(String key, Future<Uint8List> Function() load) {
    if (thumbs.length >= 32 && !thumbs.containsKey(key)) {
      thumbs.remove(thumbs.keys.first);
    }
    return thumbs.putIfAbsent(key, load);
  }

  Widget listing() {
    if (loading) {
      return quietState(
        Icons.cloud_download_outlined,
        'Loading files…',
        'Reading the current folder.',
      );
    }
    if (error != null) {
      return quietState(
        Icons.cloud_off_outlined,
        'Couldn’t open this folder',
        error!,
        action: OutlinedButton(
          onPressed: () => navigate(path),
          child: const Text('Try again'),
        ),
      );
    }
    final rows = visible;
    if (rows.isEmpty) {
      if (search.text.isNotEmpty) {
        return quietState(
          Icons.search_off,
          'No matching files',
          'Try another name or clear the search.',
          action: TextButton(
            onPressed: () {
              search.clear();
              repaint();
            },
            child: const Text('Clear search'),
          ),
        );
      }
      return quietState(
        Icons.folder_open_outlined,
        'This folder is empty',
        editable
            ? 'Drop files here or choose Upload.'
            : 'Refresh to check for new files.',
      );
    }
    final roomy = MediaQuery.sizeOf(context).width >= 1040;
    // Share a single snapshot across visible rows, even after Select All.
    late final selection = selected.toList(growable: false);
    Widget cell(BuildContext ctx, int i) {
      final row = rows[i];
      final bool dir = row['IsDir'];
      final tick = selected.contains(row);
      final kind = PreviewKind.of(row['Name']);
      final image = kind == PreviewKind.image;
      final direct = !dir && kind != PreviewKind.other;
      final ext = p.extension(row['Name']).toLowerCase();
      final (symbol, tone) = dir
          ? (Icons.folder_rounded, const Color(0xff478ede))
          : image
          ? (Icons.image_outlined, const Color(0xff198574))
          : kind == PreviewKind.audio
          ? (Icons.music_note_outlined, const Color(0xff9766cc))
          : kind == PreviewKind.video
          ? (Icons.play_circle_outline, const Color(0xff9766cc))
          : ext == '.pdf'
          ? (Icons.picture_as_pdf_outlined, const Color(0xffce5944))
          : ['.zip', '.tar', '.gz'].contains(ext)
          ? (Icons.folder_zip_outlined, const Color(0xffba7924))
          : (Icons.description_outlined, muted);
      final shade = night ? Color.lerp(tone, Colors.white, .24)! : tone;
      final Widget glyph = dir
          ? Center(
              child: CustomPaint(
                size: grid ? const Size(75, 58) : const Size(23, 18),
                painter: FolderPainter(style, night),
              ),
            )
          : grid
          ? Center(
              child: Container(
                width: 52,
                height: 64,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: shade.withValues(alpha: .08),
                  border: Border.all(color: shade.withValues(alpha: .38)),
                  borderRadius: BorderRadius.circular(curve),
                ),
                child: Icon(symbol, color: shade, size: 30),
              ),
            )
          : Icon(symbol, color: shade, size: 21);
      final time = DateTime.tryParse(row['ModTime'].toString())?.toLocal();
      final date = time == null
          ? '—'
          : MaterialLocalizations.of(context).formatShortDate(time);
      final label = Text(
        recursive ? row['Path'] : row['Name'],
        style: TextStyle(
          fontSize: 14,
          fontWeight: dir ? FontWeight.w600 : FontWeight.w500,
        ),
        overflow: TextOverflow.ellipsis,
        textAlign: grid ? TextAlign.center : null,
        maxLines: grid ? 2 : 1,
      );
      return dragItem(
        row,
        tick && selected.length > 1 ? selection : [row],
        Material(
          color: tick
              ? colors.secondaryContainer
              : !grid && inspect && i.isOdd
              ? colors.onSurface.withValues(alpha: night ? .04 : .025)
              : Colors.transparent,
          child: InkWell(
            onTap: () {
              searchFocus.unfocus();
              final keys = HardwareKeyboard.instance;
              if (!keys.isControlPressed &&
                  !keys.isMetaPressed &&
                  !keys.isShiftPressed) {
                if (direct || (compact && dir)) {
                  preview(row);
                  return;
                }
                selected.clear();
              }
              if (!selected.remove(row)) selected.add(row);
              repaint();
            },
            onLongPress: () {
              if (!selected.remove(row)) selected.add(row);
              repaint();
            },
            onDoubleTap: direct || (compact && dir) ? null : () => preview(row),
            hoverColor: colors.onSurface.withValues(alpha: .05),
            onSecondaryTapDown: (e) async {
              if (!tick) {
                selected
                  ..clear()
                  ..add(row);
                repaint();
              }
              final origin = e.globalPosition;
              final op = await showMenu<String>(
                context: context,
                position: RelativeRect.fromSize(
                  origin & Size.zero,
                  MediaQuery.sizeOf(context),
                ),
                items: [
                  for (final name in ['Open', ...operations])
                    PopupMenuItem(value: name, child: Text(name)),
                ],
              );
              if (op == 'Open') {
                preview(row);
              } else if (op != null) {
                action(op);
              }
            },
            child: grid
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        height: 70,
                        child: Center(
                          child:
                              (image &&
                                  row['Size'] > 0 &&
                                  row['Size'] <= 2000000)
                              ? SizedBox(
                                  height: 70,
                                  child: FutureBuilder<Uint8List>(
                                    future: thumbnail(
                                      '${current!.id}/${row["Path"]}/${row["ModTime"]}',
                                      () => chunk(
                                        engine,
                                        current!,
                                        row['Path'],
                                        0,
                                        row['Size'],
                                      ),
                                    ),
                                    builder: (_, s) => s.hasData
                                        ? Image.memory(
                                            s.data!,
                                            cacheWidth: 160,
                                            errorBuilder: (_, _, _) => glyph,
                                          )
                                        : glyph,
                                  ),
                                )
                              : glyph,
                        ),
                      ),
                      const SizedBox(height: 9),
                      SizedBox(
                        height: 36,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          child: label,
                        ),
                      ),
                    ],
                  )
                : Padding(
                    padding: EdgeInsets.symmetric(horizontal: narrow ? 12 : 20),
                    child: Row(
                      children: [
                        SizedBox(width: 26, child: glyph),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(right: 16),
                            child: narrow
                                ? Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      label,
                                      const SizedBox(height: 3),
                                      Text(
                                        '${dir ? "Folder" : bytes(row["Size"])}  ·  $date',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: secondary.copyWith(fontSize: 12),
                                      ),
                                    ],
                                  )
                                : label,
                          ),
                        ),
                        if (narrow)
                          icon(
                            tick ? Icons.check_circle : Icons.circle_outlined,
                            tick ? 'Deselect' : 'Select',
                            () {
                              if (!selected.remove(row)) selected.add(row);
                              repaint();
                            },
                          )
                        else ...[
                          if (roomy)
                            SizedBox(
                              width: 115,
                              child: Text(
                                dir
                                    ? 'Folder'
                                    : ext.isEmpty
                                    ? 'File'
                                    : ext.substring(1).toUpperCase(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: secondary,
                              ),
                            ),
                          SizedBox(
                            width: 103,
                            child: Text(
                              dir ? '—' : bytes(row['Size']),
                              style: secondary,
                            ),
                          ),
                          SizedBox(
                            width: 125,
                            child: Text(
                              date,
                              style: secondary,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
          ),
        ),
      );
    }

    if (grid) {
      return GridView.builder(
        padding: const EdgeInsets.all(8),
        itemCount: rows.length,
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 170,
          mainAxisExtent: 135,
        ),
        itemBuilder: cell,
      );
    }
    Widget header(String key, String label) => InkWell(
      onTap: () => changeSort(key),
      child: Row(
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: secondary.copyWith(
                fontWeight: FontWeight.w600,
                fontSize: 12,
              ),
            ),
          ),
          if (sort == key) ...[
            const SizedBox(width: 4),
            Icon(
              ascending ? Icons.arrow_upward : Icons.arrow_downward,
              color: muted,
              size: 14,
            ),
          ],
        ],
      ),
    );
    return Column(
      children: [
        if (!narrow && !short)
          Container(
            color: colors.surfaceContainerLow,
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
            child: Row(
              children: [
                Expanded(child: header('Name', 'Name')),
                if (roomy)
                  SizedBox(
                    width: 115,
                    child: Text(
                      'Kind',
                      style: secondary.copyWith(
                        fontWeight: FontWeight.w600,
                        fontSize: 12,
                      ),
                    ),
                  ),
                SizedBox(width: 103, child: header('Size', 'Size')),
                SizedBox(width: 125, child: header('ModTime', 'Modified')),
              ],
            ),
          ),
        Expanded(
          child: ListView.builder(
            itemCount: rows.length,
            itemExtent: narrow
                ? 64
                : compact
                ? 50
                : 45,
            itemBuilder: cell,
          ),
        ),
      ],
    );
  }

  void pauseQueue() {
    queue.configure(pause: !queue.paused);
    repaint();
  }

  Widget transferList() => SizedBox(
    height: fullQueue ? null : 160,
    child: Column(
      children: [
        Row(
          children: [
            const SizedBox(width: 14),
            const Text('Transfers'),
            const Spacer(),
            if (narrow) ...[
              icon(
                queue.paused ? Icons.play_arrow : Icons.pause,
                queue.paused ? 'Resume queue' : 'Pause queue',
                pauseQueue,
              ),
              icon(Icons.clear_all, 'Clear history', queue.clearHistory),
            ] else ...[
              TextButton(
                onPressed: pauseQueue,
                child: Text(queue.paused ? 'Resume queue' : 'Pause queue'),
              ),
              TextButton(
                onPressed: queue.clearHistory,
                child: const Text('Clear history'),
              ),
            ],
            icon(Icons.close, 'Hide transfers', () {
              transfers = false;
              repaint();
            }),
          ],
        ),
        Expanded(
          child: queue.jobs.isEmpty
              ? const Center(child: Text('No transfers yet'))
              : ListView.builder(
                  itemCount: queue.jobs.length,
                  itemBuilder: (_, i) {
                    final j = queue.jobs[i];
                    final total = j['total'] ?? 0;
                    final rate =
                        '${bytes(j["speed"] ?? 0)}/s${remaining(j["eta"])}';
                    final status = '${j["state"]}   ${j["detail"] ?? ""}';
                    final destination = j['to'] == null
                        ? j['target'] ?? 'Destination unavailable'
                        : '${drives.where((d) => d.id == j["to"]).firstOrNull?.name ?? "Removed drive"} / ${j["target"]}';
                    final progress = j['state'] == 'Copying'
                        ? LinearProgressIndicator(
                            value: total == 0
                                ? null
                                : (j['bytes'] / total).clamp(0.0, 1.0),
                          )
                        : null;
                    return ListTile(
                      title: Tooltip(
                        message: '$status\n$destination',
                        child: Text(
                          narrow
                              ? p.basename(j["source"])
                              : '${p.basename(j["source"])}   ·   $status',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      subtitle: narrow
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  progress == null ? status : '$status $rate',
                                ),
                                ?progress,
                              ],
                            )
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  destination,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: secondary,
                                ),
                                ?progress,
                              ],
                            ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!narrow && j['state'] == 'Copying') Text(rate),
                          if (queue.active(j))
                            icon(
                              Icons.close,
                              'Cancel',
                              j['state'] == 'Queued' || j['state'] == 'Copying'
                                  ? () => guard(() => queue.stop(j))
                                  : null,
                            )
                          else if (j['state'] != 'Complete')
                            icon(
                              Icons.refresh,
                              'Retry',
                              () => guard(() async => queue.retry(j)),
                            ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    ),
  );
  Widget footer() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
    child: Row(
      children: [
        Text(
          !connected
              ? current == null
                    ? 'Local workspace'
                    : 'Disconnected'
              : '${visible.length} ${visible.length == 1 ? 'item' : 'items'}${selected.isEmpty ? '' : '   ·   ${selected.length} selected'}',
          style: secondary,
        ),
        const Spacer(),
        if (connected)
          Text(
            mountedDrive
                ? volumeSummary(current!)
                : current!.readOnly
                ? 'Read only'
                : 'Read and write',
            style: secondary,
          ),
      ],
    ),
  );
}
