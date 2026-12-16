part of 'main.dart';

extension _Adaptive on _HomeState {
  Size get viewport => MediaQuery.sizeOf(context);
  bool get compact => viewport.width < 880 || viewport.height < 560;
  bool get narrow => viewport.width < 580;
  bool get short => viewport.height < 460;
  bool get inspect => !compact && viewport.width >= 1500 && connected;
  bool get fullQueue => transfers && (compact || viewport.height < 680);

  Widget navigationDrawer() => Drawer(
    width: (viewport.width - 36).clamp(264, 320),
    child: SafeArea(
      child: LayoutBuilder(
        builder: (_, box) => SingleChildScrollView(
          child: SizedBox(
            height: box.maxHeight.clamp(550, double.infinity),
            child: sidebar(),
          ),
        ),
      ),
    ),
  );

  Widget compactHeader() {
    final c = current;
    final pending = c != null && changing.contains(c.id);
    final status = pending
        ? 'Updating…'
        : !connected
        ? 'Disconnected'
        : mountedDrive
        ? 'Mounted'
        : c!.readOnly
        ? 'Read only'
        : 'Read and write';
    return Material(
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(
          children: [
            icon(
              Icons.menu,
              'Drives',
              () => scaffold.currentState?.openDrawer(),
            ),
            if (!narrow && c != null) ...[
              providerMark(c.provider),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c?.name ?? 'r2Drive',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: heading.copyWith(
                      fontSize: style == Style.comic ? 21 : 17,
                    ),
                  ),
                  if (c != null && !short)
                    Text(
                      status,
                      style: secondary.copyWith(fontSize: 12),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            if (c != null) ...[
              if (!macStore && connected)
                icon(
                  mountedDrive ? Icons.eject_rounded : Icons.dns_outlined,
                  mountedDrive ? 'Eject' : 'Mount',
                  pending || loading ? null : () => activateMount(c),
                ),
              if (!narrow || !connected)
                TextButton(
                  onPressed: pending || loading
                      ? null
                      : () => toggleConnection(c),
                  child: Text(connected ? 'Disconnect' : 'Connect'),
                )
              else
                icon(
                  Icons.power_settings_new,
                  'Disconnect',
                  pending || loading ? null : () => toggleConnection(c),
                ),
              popup(driveActions(c), label: 'Drive options'),
            ],
          ],
        ),
      ),
    );
  }

  void editPath() => guard(() async {
    final next = await prompt(context, 'Relative path', value: path);
    if (next != null) await navigate(relative(next));
  });
  void bookmark() {
    final key = '${current!.id}/$path';
    if (!bookmarks.remove(key)) bookmarks.add(key);
    persist();
  }

  void changeSort(String key) {
    ascending = sort != key || !ascending;
    sort = key;
    repaint();
  }

  Widget compactTools() {
    final filtering = showFilter || search.text.isNotEmpty || recursive;
    final tight = viewport.width < 400;
    final commands = <String, VoidCallback>{
      if (selected.length == 1) 'Open': () => preview(selected.single),
      for (final op in operations) op: () => action(op),
      if (editable) ...{'Upload files': pickFiles, 'Upload folder': pickFolder},
      if (visible.isNotEmpty)
        'Select all': () {
          selected.addAll(visible);
          repaint();
        },
      if (history.isNotEmpty) 'Back': () => back(true),
      if (forward.isNotEmpty) 'Forward': () => back(false),
      if (tight || filtering || selected.isNotEmpty)
        'Refresh': () => navigate(path),
      'Go to path': editPath,
      bookmarks.contains('${current!.id}/$path')
              ? 'Remove bookmark'
              : 'Bookmark':
          bookmark,
      for (final entry in const {
        'Name': 'name',
        'Size': 'size',
        'ModTime': 'date',
      }.entries)
        'Sort by ${entry.value}${sort == entry.key
            ? ascending
                  ? " ↑"
                  : " ↓"
            : ""}': () =>
            changeSort(entry.key),
      'Transfers': () {
        transfers = true;
        repaint();
      },
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      child: Row(
        children: [
          if (filtering) ...[
            Expanded(child: searchBox()),
            icon(Icons.close, 'Close search', () {
              searchFocus.unfocus();
              showFilter = false;
              search.clear();
              selected.clear();
              if (recursive) {
                recursive = false;
                navigate(path);
              } else {
                repaint();
              }
            }),
          ] else if (selected.isNotEmpty) ...[
            icon(Icons.close, 'Clear selection', () {
              selected.clear();
              repaint();
            }),
            Expanded(
              child: Text(
                '${selected.length} selected',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            icon(Icons.download_outlined, 'Download', download),
          ] else ...[
            if (path.isNotEmpty)
              icon(Icons.arrow_upward, 'Parent', () => navigate(parent(path))),
            Expanded(
              child: TextButton(
                style: TextButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: editPath,
                child: Text(
                  path.isEmpty ? 'All files' : p.posix.basename(path),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (editable && (!tight || path.isEmpty))
              icon(Icons.upload_rounded, 'Upload files', pickFiles),
            if (!narrow)
              icon(
                bookmarks.contains('${current!.id}/$path')
                    ? Icons.bookmark
                    : Icons.bookmark_outline,
                'Bookmark',
                bookmark,
              ),
            icon(Icons.search, 'Search', () {
              showFilter = true;
              repaint();
              searchFocus.requestFocus();
            }),
            if (!tight || !editable)
              icon(Icons.refresh, 'Refresh', () => navigate(path)),
          ],
          if (!filtering || !narrow) switchView(),
          popup(commands, label: 'File actions'),
        ],
      ),
    );
  }

  Widget compactMount() {
    final disk = stats[current!.id]?['diskCache'];
    final pending = disk == null
        ? null
        : disk['uploadsQueued'] + disk['uploadsInProgress'];
    return Material(
      color: colors.secondaryContainer,
      child: Row(
        children: [
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              disk == null
                  ? 'Checking mount…'
                  : '$pending pending  ·  ${disk["erroredFiles"]} failed',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (!current!.readOnly)
            icon(
              Icons.cloud_upload_outlined,
              'Sync now or retry pending writes',
              () => guard(() => engine.flush(current!)),
            ),
          icon(Icons.open_in_new, 'Open volume', () => reveal(current!)),
        ],
      ),
    );
  }

  Widget inspector() {
    final c = current!;
    final row = selected.length == 1 ? selected.single : null;
    final file = row != null && !row['IsDir'];
    final modified = DateTime.tryParse(row?['ModTime'].toString() ?? '')
        ?.toLocal();
    Widget detail(String label, String value) => Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: secondary),
          const SizedBox(height: 5),
          SelectableText(value),
        ],
      ),
    );
    return SizedBox(
      width: (viewport.width * .21).clamp(300, 400),
      child: Material(
        color: colors.surfaceContainerLow,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(selected.isEmpty ? 'Location' : 'Selection', style: secondary),
            const SizedBox(height: 10),
            Text(
              row?['Name'] ??
                  (selected.isEmpty ? c.name : '${selected.length} items'),
              style: heading,
            ),
            if (selected.isNotEmpty) ...[
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  if (row != null)
                    FilledButton(
                      onPressed: () => preview(row),
                      child: Text(file ? 'Preview' : 'Open folder'),
                    ),
                  OutlinedButton(
                    onPressed: download,
                    child: const Text('Download'),
                  ),
                ],
              ),
              if (file) detail('Size', bytes(row['Size'])),
              if (modified != null)
                detail(
                  'Modified',
                  MaterialLocalizations.of(context).formatMediumDate(modified),
                ),
            ] else
              detail('Contents', '${visible.length} items'),
            detail('Path', '/${row?["Path"] ?? path}'),
            detail(
              'Storage',
              c.sample ? 'On this Mac' : providers[c.provider]!.$1,
            ),
            if (c.bucket.isNotEmpty) detail('Bucket', c.bucket),
            detail('Access', c.readOnly ? 'Read only' : 'Read and write'),
            if (mountedDrive) detail('Volume', volumeSummary(c)),
          ],
        ),
      ),
    );
  }
}
