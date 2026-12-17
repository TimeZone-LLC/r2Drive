part of 'main.dart';

extension _Workspace on _HomeState {
  bool get night => colors.brightness == Brightness.dark;
  Color get muted => Color.alphaBlend(
    colors.onSurface.withValues(alpha: night ? .68 : .65),
    colors.surface,
  );
  Color get good => night ? const Color(0xff60d5a1) : const Color(0xff10764c);
  double get curve => style == Style.retro
      ? 0
      : style == Style.comic
      ? 4
      : 8;
  TextStyle get secondary => TextStyle(color: muted, fontSize: 13);
  TextStyle get heading => Theme.of(context).textTheme.titleLarge!.copyWith(
    fontSize: style == Style.comic ? 29 : 23,
    letterSpacing: style == Style.comic ? .5 : -.55,
  );
  Widget providerMark(Provider type, {double size = 34}) {
    final (icon, tint) = switch (type) {
      Provider.r2 => (Icons.cloud_rounded, const Color(0xffef761b)),
      Provider.aws => (Icons.inventory_2_rounded, const Color(0xffbd7407)),
      Provider.s3 => (Icons.storage_rounded, const Color(0xff357ec4)),
      Provider.sftp => (Icons.terminal_rounded, const Color(0xff148c77)),
      Provider.sample => (Icons.photo_library_rounded, const Color(0xffaa5624)),
    };
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tint.withValues(alpha: night ? .18 : .11),
        borderRadius: BorderRadius.circular(curve),
        border: style == Style.shad
            ? null
            : Border.all(
                color: colors.outlineVariant,
                width: style == Style.comic ? 2 : 1,
              ),
      ),
      child: Icon(
        icon,
        color: night ? Color.lerp(tint, Colors.white, .29) : tint,
        size: size * .62,
      ),
    );
  }

  Widget smallAction(
    IconData glyph,
    String text,
    VoidCallback tap, {
    Widget? trailing,
  }) => ListTile(
    leading: Icon(glyph, size: 19, color: colors.onSurfaceVariant),
    title: Text(
      text,
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      overflow: TextOverflow.ellipsis,
    ),
    minTileHeight: compact ? 48 : 40,
    minLeadingWidth: 20,
    horizontalTitleGap: 10,
    onTap: tap,
    trailing: trailing,
  );
  Widget section(String name) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 22, 8, 8),
    child: Text(
      name,
      style: secondary.copyWith(fontSize: 12, fontWeight: FontWeight.w600),
    ),
  );
  Map<String, VoidCallback> driveActions(Connection c) => {
    if (!changing.contains(c.id))
      offline(c) ? 'Connect' : 'Disconnect': () => toggleConnection(c),
    if (!macStore && !offline(c))
      engine.mounts.containsKey(c.id) ? 'Eject' : 'Mount': () =>
          activateMount(c),
    if (!c.sample && !(macStore && c.linked) && !changing.contains(c.id))
      c.readOnly ? 'Enable writes' : 'Make read only': () => changeAccess(c),
    if (c.shareable) 'Share connection': () => share(c),
    if (c.sample)
      'Close sample drive': () => forget(c)
    else
      'Remove drive': () => forget(c),
  };
  Widget driveRow(Connection c) => dropZone(c, '', driveEntry(c));
  Widget driveEntry(Connection c) {
    final mounted = engine.mounts.containsKey(c.id);
    final status = changing.contains(c.id)
        ? 'Updating…'
        : offline(c)
        ? 'Disconnected'
        : mounted
        ? 'Mounted'
        : current == c && loading
        ? 'Loading…'
        : current == c && error != null
        ? 'Unavailable'
        : engine.configured.contains(c.id)
        ? 'Connected'
        : 'Saved';
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: current == c
            ? Color.alphaBlend(
                colors.onSurface.withValues(alpha: night ? .1 : .075),
                colors.surfaceContainerLow,
              )
            : Colors.transparent,
        borderRadius: BorderRadius.circular(curve),
        child: InkWell(
          borderRadius: BorderRadius.circular(curve),
          onTap: () => open(c),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(9, 10, 0, 10),
            child: Row(
              children: [
                providerMark(c.provider, size: 31),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          if (status == 'Connected' || mounted) ...[
                            Icon(Icons.circle, size: 7, color: good),
                            const SizedBox(width: 5),
                          ],
                          Expanded(
                            child: Text(
                              status,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: secondary.copyWith(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                popup(
                  driveActions(c),
                  label: 'Drive options',
                  child: const Padding(
                    padding: EdgeInsets.all(8),
                    child: Icon(Icons.more_horiz, size: 18),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget sidebar() => Material(
    color: colors.surfaceContainerLow,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 19, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9),
            child: Row(
              children: [
                Image.asset('assets/drive.png', width: 30, height: 30),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'r2Drive',
                    style: heading.copyWith(
                      fontSize: style == Style.comic ? 28 : 21,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          popup(
            addMenu,
            label: 'Add storage',
            child: Container(
              height: compact ? 44 : 39,
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(curve),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add, size: 18),
                  SizedBox(width: 7),
                  Text(
                    'Add drive',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                section('Drives'),
                if (drives.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      'Saved drives will appear here.',
                      style: secondary,
                    ),
                  ),
                for (final c in drives) driveRow(c),
                if (bookmarks.isNotEmpty) ...[
                  section('Favorites'),
                  for (final b in bookmarks)
                    if (drives.any((d) => d.id == b.substring(0, 24)))
                      dropZone(
                        drives.firstWhere((c) => c.id == b.substring(0, 24)),
                        b.substring(25),
                        smallAction(
                          Icons.bookmark_outline,
                          b.substring(25).isEmpty
                              ? drives
                                    .firstWhere(
                                      (c) => c.id == b.substring(0, 24),
                                    )
                                    .name
                              : b.substring(25),
                          () => open(
                            drives.firstWhere(
                              (c) => c.id == b.substring(0, 24),
                            ),
                            b.substring(25),
                          ),
                        ),
                      ),
                ],
              ],
            ),
          ),
          const Divider(),
          const SizedBox(height: 8),
          smallAction(
            Icons.swap_vert_rounded,
            'Transfers',
            () {
              scaffold.currentState?.closeDrawer();
              transfers = !transfers;
              repaint();
            },
            trailing: queue.jobs.any(queue.active)
                ? Text('${queue.jobs.where(queue.active).length}')
                : null,
          ),
          smallAction(
            Icons.lock_outline_rounded,
            'Encrypted sync',
            () => guard(() async {
              final incoming = await syncDialog(context, vault, drives);
              if (incoming != null) {
                for (final c in incoming) {
                  if (!drives.any((d) => d.id == c.id)) drives.add(c);
                }
                persist();
                if (current == null && drives.isNotEmpty) open(drives.first);
              }
            }),
          ),
          smallAction(Icons.palette_outlined, 'Appearance', appearanceDialog),
          smallAction(
            Icons.tune_rounded,
            'Settings',
            preferences,
            trailing: icon(Icons.power_settings_new, 'Quit safely', quit),
          ),
        ],
      ),
    ),
  );

  void appearanceDialog() => showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final choice = selectedPalette(
          style,
          ref.read(paletteChoice)[style.name],
        );
        return AlertDialog(
          scrollable: true,
          title: const Text('Appearance'),
          content: SizedBox(
            width: 405,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Style'),
                const SizedBox(height: 10),
                SegmentedButton<Style>(
                  segments: [
                    for (final s in Style.values)
                      ButtonSegment(value: s, label: Text(s.label)),
                  ],
                  showSelectedIcon: false,
                  selected: {style},
                  onSelectionChanged: (v) {
                    ref.read(appearance.notifier).choose(v.first);
                    settings['style'] = v.first.name;
                    persist();
                    update(() {});
                  },
                ),
                const SizedBox(height: 24),
                const Text('Color palette'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in palettes[style]!.entries)
                      ChoiceChip(
                        label: Text(paletteLabel(entry.key)),
                        selected: entry.key == choice,
                        showCheckmark: false,
                        avatar: CircleAvatar(
                          backgroundColor: Color(
                            (night ? entry.value.dark : entry.value.light)
                                .primary,
                          ),
                          child: choice == entry.key
                              ? Icon(
                                  Icons.check,
                                  size: 15,
                                  color: Color(
                                    (night
                                            ? entry.value.dark
                                            : entry.value.light)
                                        .onPrimary,
                                  ),
                                )
                              : null,
                        ),
                        onSelected: (_) {
                          ref
                              .read(paletteChoice.notifier)
                              .choose(style, entry.key);
                          settings['palettes'] = ref.read(paletteChoice);
                          persist();
                          update(() {});
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 24),
                const Text('Brightness'),
                const SizedBox(height: 10),
                SegmentedButton<ThemeMode>(
                  segments: [
                    for (final m in ThemeMode.values)
                      ButtonSegment(
                        value: m,
                        label: Text(paletteLabel(m.name)),
                      ),
                  ],
                  selected: {ref.read(brightnessMode)},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) {
                    ref.read(brightnessMode.notifier).choose(v.first);
                    settings['mode'] = v.first.name;
                    persist();
                    update(() {});
                  },
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Done'),
            ),
          ],
        );
      },
    ),
  );

  Widget driveHeader(Connection c) {
    final pending = changing.contains(c.id);
    final retro = style == Style.retro;
    final sub = [
      if (c.sample)
        'On this Mac'
      else if (c.name != providers[c.provider]!.$1)
        providers[c.provider]!.$1,
      if (c.bucket.isNotEmpty) c.bucket,
      if (c.linked) 'Local profile',
      if (c.readOnly) 'Read only',
    ].join('   ·   ');
    return Material(
      color: retro ? colors.primary : colors.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.name,
                    style: heading.copyWith(
                      color: retro ? colors.onPrimary : null,
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    sub.isEmpty ? c.host : sub,
                    style: secondary.copyWith(
                      color: retro ? colors.onPrimary : null,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (!macStore && !offline(c)) ...[
              FilledButton.icon(
                style: retro
                    ? FilledButton.styleFrom(
                        backgroundColor: colors.surface,
                        foregroundColor: colors.onSurface,
                      )
                    : null,
                onPressed: pending || loading ? null : () => activateMount(c),
                icon: Icon(
                  mountedDrive ? Icons.eject_rounded : Icons.dns_outlined,
                  size: 17,
                ),
                label: Text(mountedDrive ? 'Eject' : 'Mount'),
              ),
              const SizedBox(width: 9),
            ],
            if (offline(c))
              FilledButton.icon(
                onPressed: pending ? null : () => toggleConnection(c),
                icon: const Icon(Icons.power_settings_new_rounded, size: 17),
                label: Text(pending ? 'Connecting…' : 'Connect'),
              )
            else
              OutlinedButton.icon(
                style: retro
                    ? OutlinedButton.styleFrom(backgroundColor: colors.surface)
                    : null,
                onPressed: pending || loading
                    ? null
                    : () => toggleConnection(c),
                icon: const Icon(Icons.power_settings_new_rounded, size: 17),
                label: Text(pending ? 'Disconnecting…' : 'Disconnect'),
              ),
            if (c.shareable) ...[
              const SizedBox(width: 6),
              icon(Icons.ios_share, 'Share connection', () => share(c)),
            ],
          ],
        ),
      ),
    );
  }

  Widget quietState(
    IconData icon,
    String title,
    String body, {
    Widget? action,
  }) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 39, color: muted),
          const SizedBox(height: 14),
          Text(title, style: heading, textAlign: TextAlign.center),
          const SizedBox(height: 7),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 370),
            child: Text(
              body,
              textAlign: TextAlign.center,
              style: secondary.copyWith(height: 1.5),
            ),
          ),
          if (action != null) ...[const SizedBox(height: 16), action],
        ],
      ),
    ),
  );
  Widget welcome() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: SizedBox(
        width: 455,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Add your first drive', style: heading.copyWith(fontSize: 30)),
            const SizedBox(height: 6),
            Text(
              'Choose a storage service to browse files on this computer.',
              style: secondary.copyWith(fontSize: 14),
            ),
            if (macStore) ...[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: openSample,
                icon: const Icon(Icons.photo_library_outlined, size: 18),
                label: const Text('Open sample drive'),
              ),
              const SizedBox(height: 5),
              Text(
                'Explore five files offline. No account needed.',
                style: secondary,
              ),
            ],
            const SizedBox(height: 23),
            for (final e in providers.entries) ...[
              InkWell(
                onTap: () => add(e.key),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 13,
                    horizontal: 5,
                  ),
                  child: Row(
                    children: [
                      providerMark(e.key, size: 40),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              e.value.$1,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              [
                                'Account ID and bucket keys',
                                'Region and IAM access keys',
                                'Custom endpoint and access keys',
                                'Server, sign-in and host key',
                              ][e.key.index],
                              style: secondary,
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right, size: 18, color: muted),
                    ],
                  ),
                ),
              ),
              const Divider(),
            ],
            const SizedBox(height: 15),
            TextButton.icon(
              onPressed: importFile,
              icon: const Icon(Icons.file_open_outlined, size: 18),
              label: const Text('Import encrypted connection'),
            ),
          ],
        ),
      ),
    ),
  );
}

class FolderPainter extends CustomPainter {
  final Style look;
  final bool dark;
  const FolderPainter(this.look, this.dark);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64, size.height / 50);
    final retro = look == Style.retro;
    final smooth = look == Style.shad;
    final front = retro
        ? const Color(0xffffdb5f)
        : dark
        ? const Color(0xff79b8ff)
        : const Color(0xff66adf5);
    final back = retro ? const Color(0xffb58a17) : const Color(0xff397dc9);
    final border = Paint()
      ..color = const Color(0xff18191d)
      ..strokeWidth = look == Style.comic ? 2.6 : 1.5
      ..style = PaintingStyle.stroke;
    final tab = Path()
      ..moveTo(1, 43)
      ..lineTo(1, 6)
      ..quadraticBezierTo(1, 1, 6, 1)
      ..lineTo(24, 1)
      ..lineTo(31, 7)
      ..lineTo(58, 7)
      ..quadraticBezierTo(63, 7, 63, 12)
      ..lineTo(63, 43)
      ..close();
    canvas.drawPath(tab, Paint()..color = back);
    if (!smooth) canvas.drawPath(tab, border);
    canvas.drawRect(
      const Rect.fromLTWH(5, 11, 54, 6),
      Paint()..color = Colors.white,
    );
    final face = RRect.fromRectAndRadius(
      const Rect.fromLTWH(1, 14, 62, 35),
      Radius.circular(retro ? 1 : 5),
    );
    canvas.drawRRect(face, Paint()..color = front);
    if (!smooth) canvas.drawRRect(face, border);
  }

  @override
  bool shouldRepaint(FolderPainter old) => old.look != look || old.dark != dark;
}
