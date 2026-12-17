import 'dart:convert';
import 'dart:js_interop';
import 'package:jaspr/client.dart';
import 'package:jaspr/dom.dart';
import 'styles.dart';
import 'package:r2drive_core/r2drive_core.dart' hide Provider;
import 'package:r2drive_core/r2drive_core.dart' as core;
import 'package:web/web.dart' as web;

@JS('cloud')
external JSPromise<JSString> cloud(JSString op, JSString args);
@JS('onDriveDrop')
external set onDriveDrop(JSFunction handler);
void main() {
  Jaspr.initializeApp();
  runApp(const Workspace(), attachTo: '#workspace');
}

class Workspace extends StatefulComponent {
  const Workspace({super.key});
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  String palette = '', mode = 'System';
  String theme = 'Shad',
      notice = '',
      path = '',
      preview = '',
      file = '',
      cursor = '',
      provider = 'r2';
  bool showThemes = false;
  bool showUpload = false;
  String filter = '', expanded = '';
  bool previewError = false;
  bool busy = false, adding = false, readOnly = false;
  List? drives;
  Json? selected;
  List items = [];
  @override
  void initState() {
    super.initState();
    onDriveDrop = ((JSString prefix) {
      if (canDrop) upload(prefix.toDart, drop: true);
    }).toJS;
    mode = web.window.localStorage.getItem('mode') ?? 'System';
    apply(web.window.localStorage.getItem('look') ?? theme);
  }

  void apply(String name) {
    theme = themes.containsKey(name) ? name : 'Shad';
    final style = core.Style.values.byName(theme.toLowerCase());
    palette = selectedPalette(
      style,
      web.window.localStorage.getItem('palette-$theme'),
    );
    final sheet = themes[theme]![palette]!;
    String css(int color) =>
        '#${color.toRadixString(16).padLeft(8, '0').substring(2)}';
    String rules(DriveColors colors, bool dark) {
      final shade = theme == 'Retro'
          ? colors.backdrop
          : theme == 'Comic'
          ? colors.paper
          : colors.panel;
      final panel = theme == 'Comic' ? colors.panel : colors.paper;
      return '''#workspace #arcane-root {
        --drive-shade:${css(shade)};
        --drive-accent:${css(colors.primary)};
        --drive-on-accent:${css(colors.onPrimary)};
        --drive-paper:${css(panel)};
        --drive-line:${css(colors.line)};
        --drive-input:${dark ? '#232326' : '#fff'};
        color:${css(colors.ink)} !important;
        background:var(--drive-shade) !important;
        color-scheme:${dark ? 'dark' : 'light'};
      }''';
    }

    final swatch = palettes[style]![palette]!;
    final light = rules(swatch.light, false), dark = rules(swatch.dark, true);
    web.document.getElementById('theme')!.textContent =
        sheet.baseCss +
        switch (mode) {
          'Dark' => dark,
          'Light' => light,
          _ => '$light @media(prefers-color-scheme:dark){$dark}',
        };
    web.window.localStorage.setItem('look', theme);
  }

  String read(String id) =>
      (web.document.getElementById(id) as web.HTMLInputElement).value;
  Future<dynamic> call(String op, Json data) async =>
      jsonDecode((await cloud(op.toJS, jsonEncode(data).toJS).toDart).toDart);
  void run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      notice = '';
    });
    try {
      await action();
    } catch (e) {
      notice = e is FormatException
          ? e.message
          : drives == null
          ? 'Check the account details and separate vault passphrase (12+ characters).'
          : 'Request failed. Check permissions, bucket CORS and connectivity. Sign in again if the vault changed.';
    } finally {
      setState(() {
        busy = false;
      });
    }
  }

  Component btn(String name, void Function() action, {bool primary = false}) =>
      button(
        [Component.text(name)],
        classes: primary ? 'primary' : '',
        disabled: busy,
        onClick: action,
      );
  Component field(String id, String name, {bool secret = false}) => label([
    Component.text(name),
    input<String>(
      id: id,
      type: secret ? InputType.password : InputType.text,
      attributes: {'autocomplete': 'off'},
    ),
  ]);
  Component heading(String name) => h1([Component.text(name)]);
  Component actions(List<Component> children) =>
      div(children, classes: 'actions');
  void signIn(bool create) => run(() async {
    drives = await call('login', {
      'email': read('email'),
      'password': read('password'),
      'phrase': read('phrase'),
      'create': create,
    });
  });
  List<Component> login() => [
    div([
      img(src: 'storage.svg', width: 298, height: 232, alt: ''),
      h2([Component.text('Your files stay in your bucket.')]),
      p([
        Component.text(
          'This browser connects directly to R2 and S3. Only your encrypted connections sync between devices.',
        ),
      ]),
    ], classes: 'illustration'),
    div([
      heading('Open your vault'),
      field('email', 'Email'),
      field('password', 'Account password', secret: true),
      field('phrase', 'Vault passphrase · 12+ characters', secret: true),
      actions([
        btn('Unlock', () => signIn(false), primary: true),
        btn('Create account', () => signIn(true)),
      ]),
      p([
        Component.text(
          'Use a separate vault passphrase. Resetting your account password cannot recover it.',
        ),
      ]),
    ], classes: 'signin'),
  ];
  void add() => run(() async {
    final c = Connection(
      id: newId(),
      provider: core.Provider.values.byName(provider),
      name: read('name'),
      host: provider == 'aws' ? '' : read('host'),
      bucket: read('bucket'),
      access: read('access'),
      secret: read('secret'),
      token: read('token'),
      readOnly: readOnly,
      region: provider == 'r2' ? 'auto' : read('region'),
    );
    drives = await call('add', c.json);
    adding = false;
  });
  List<Component> editor() => [
    heading('Connect a bucket'),
    actions([
      for (final k in ['r2', 'aws', 's3'])
        btn(
          k.toUpperCase(),
          () => setState(() => provider = k),
          primary: k == provider,
        ),
    ]),
    field('name', 'Drive name'),
    if (provider != 'aws')
      field(
        'host',
        provider == 'r2' ? 'Cloudflare account ID' : 'Endpoint origin',
      ),
    field('bucket', 'Bucket'),
    if (provider != 'r2') field('region', 'Region'),
    field('access', 'Access key ID'),
    field('secret', 'Secret access key', secret: true),
    field('token', 'Session token (optional)', secret: true),
    btn(
      readOnly ? 'Read only' : 'Read and write',
      () => setState(() => readOnly = !readOnly),
      primary: readOnly,
    ),
    p([
      Component.text(
        'This setting applies in r2Drive. Limit access at your provider too.',
      ),
    ]),
    actions([
      btn('Test and save', add, primary: true),
      btn('Cancel', () => setState(() => adding = false)),
    ]),
    heading('Bucket CORS'),
    p([
      Component.text(
        'Allow this origin in your bucket settings before connecting.',
      ),
    ]),
    pre([
      Component.text(
        jsonEncode([
          {
            'AllowedOrigins': [web.window.location.origin],
            'AllowedMethods': ['GET', 'HEAD', 'PUT', 'POST', 'DELETE'],
            'AllowedHeaders': ['*'],
            'ExposeHeaders': ['ETag', 'Content-Range', 'Accept-Ranges'],
          },
        ]),
      ),
    ]),
  ];
  Future<void> list(Json drive, String prefix, {bool more = false}) async {
    final page = await call('list', {
      'id': drive['id'],
      'path': prefix,
      'cursor': more ? cursor : '',
    });
    if (!more) {
      items = [];
      if (selected?['id'] != drive['id'] || path != prefix) {
        filter = '';
        showUpload = false;
      }
    }
    expanded = '';
    items.addAll(page['items']);
    cursor = page['cursor'] ?? '';
    path = prefix;
    selected = drive;
    preview = '';
  }

  List<Component> home() => [
    heading('Connections'),
    if (drives!.isEmpty)
      p([
        Component.text(
          'Add an R2 or S3 bucket here, or merge connections from r2Drive on your desktop.',
        ),
      ]),
    for (final d in drives!)
      div([
        btn('${d["name"]}   /   ${d["bucket"]}', () => run(() => list(d, ''))),
        btn(
          'Remove',
          () => run(() async {
            if (web.window.confirm(
              'Remove from synced vault? Local copies and remote files remain.',
            ))
              drives = await call('remove', {'id': d['id']});
          }),
        ),
      ], classes: 'row'),
    actions([
      btn(
        'Add bucket',
        () => setState(() {
          adding = true;
          readOnly = false;
        }),
        primary: true,
      ),
    ]),
  ];
  Json request(String key) => {'id': selected!['id'], 'path': key};
  void openFile(String key, bool download) => run(() async {
    final String url = await call('url', request(key));
    if (download) {
      (web.document.createElement('a') as web.HTMLAnchorElement)
        ..href = url
        ..target = '_blank'
        ..rel = 'noopener noreferrer'
        ..download = key.split('/').last
        ..click();
    } else {
      file = key;
      preview = url;
      previewError = false;
      web.window.requestAnimationFrame(
        ((num _) {
          final modal =
              web.document.getElementById('file-preview')
                  as web.HTMLDialogElement?;
          modal?.showModal();
        }).toJS,
      );
    }
  });
  Component previewDialog() {
    final kind = PreviewKind.of(file);
    final title = file.split('/').last;
    void failed(dynamic _) => setState(() => previewError = true);
    return dialog(
      [
        div([
          strong([Component.text(title)]),
          btn('Open file', () => openFile(file, true)),
          btn('Close preview', () => setState(() => preview = '')),
        ], classes: 'actions'),
        if (previewError)
          p([
            Component.text(
              'Your browser could not play this file. Open the original to try another app.',
            ),
          ])
        else if (kind == PreviewKind.image)
          img(
            src: preview,
            classes: 'preview',
            alt: title,
            events: {'error': failed},
          )
        else if (kind == PreviewKind.audio)
          audio(
            [],
            src: preview,
            controls: true,
            autoplay: true,
            events: {'error': failed},
          )
        else
          video(
            [],
            src: preview,
            controls: true,
            autoplay: true,
            attributes: {'playsinline': ''},
            events: {'error': failed},
          ),
      ],
      id: 'file-preview',
      attributes: {'aria-label': title},
      events: {'cancel': (_) => setState(() => preview = '')},
    );
  }

  String fileType(Json item) {
    if (item['folder'] == true) return 'Folder';
    final name = item['path'] as String;
    final kind = PreviewKind.of(name);
    final size = item['size'] as num? ?? 0;
    var value = size.toDouble();
    int unit = 0;
    while (value >= 1024 && unit < 4) {
      value /= 1024;
      unit++;
    }
    final label = kind == PreviewKind.other
        ? 'File'
        : kind == PreviewKind.pdf
        ? 'PDF'
        : paletteLabel(kind.name);
    return '$label · ${value.toStringAsFixed(unit == 0 ? 0 : 1)} ${['B', 'KiB', 'MiB', 'GiB', 'TiB'][unit]}';
  }

  Component fileRow(Json item) {
    final String key = item['path'];
    final folder = item['folder'] == true;
    final name = key.substring(path.length);
    final open = expanded == key;
    final icon = folder ? 'folder' : PreviewKind.of(name).name;
    return div(
      [
        span(
          [],
          classes: 'file-icon $icon',
          attributes: {'aria-hidden': 'true'},
        ),
        div([
          btn(
            name,
            () => folder
                ? run(() => list(selected!, key))
                : openFile(key, !PreviewKind.of(key).media),
          ),
          span([Component.text(fileType(item))], classes: 'file-meta'),
        ], classes: 'file-info'),
        if (!folder) ...[
          button(
            [Component.text(open ? 'Less' : 'More')],
            classes: 'file-toggle',
            disabled: busy,
            attributes: {
              'aria-expanded': open.toString(),
              'aria-label': 'Options for $name',
            },
            onClick: () => setState(() => expanded = open ? '' : key),
          ),
          div([
            btn('Open file', () => openFile(key, true)),
            if (selected!['readOnly'] != true)
              btn(
                'Delete',
                () => run(() async {
                  if (web.window.confirm('Permanently delete $key?')) {
                    await call('delete', request(key));
                    await list(selected!, path);
                  }
                }),
              ),
          ], classes: open ? 'file-actions expanded' : 'file-actions'),
        ],
      ],
      attributes: {if (folder && canDrop) 'data-drop-path': key},
      classes: folder ? 'entry folder' : 'entry',
      key: ValueKey(key),
    );
  }

  bool get canDrop =>
      !busy &&
      selected != null &&
      selected!['readOnly'] != true &&
      preview.isEmpty &&
      !adding &&
      !showThemes;

  void upload(String destination, {bool drop = false}) => run(() async {
    final drive = selected!;
    if (drive['readOnly'] == true || !destination.startsWith(path)) return;
    if (!web.window.confirm(
      'Upload to ${drive["name"]} / $destination? Existing files will be skipped.',
    ))
      return;
    final result = await call('upload', {
      'id': drive['id'],
      'path': destination,
      'drop': drop,
      'existing': [for (final item in items) item['path']],
    });
    await list(drive, path);
    notice = '${result["uploaded"]} uploaded, ${result["skipped"]} skipped.';
  });

  List<Component> files() {
    final writable = selected!['readOnly'] != true;
    final matches = items
        .where(
          (item) => item['path']
              .toString()
              .substring(path.length)
              .toLowerCase()
              .contains(filter.toLowerCase()),
        )
        .toList();
    return [
      actions([
        btn(
          'Connections',
          () => setState(() {
            selected = null;
            preview = '';
          }),
        ),
        if (path.isNotEmpty)
          btn(
            'Up',
            () => run(
              () => list(selected!, path.replaceFirst(RegExp(r'[^/]+/$'), '')),
            ),
          ),
        btn('Refresh', () => run(() => list(selected!, path))),
        if (writable)
          button(
            [Component.text(showUpload ? 'Hide' : 'Upload')],
            classes: 'upload-toggle primary',
            disabled: busy,
            attributes: {'aria-expanded': showUpload.toString()},
            onClick: () => setState(() => showUpload = !showUpload),
          ),
      ]),
      heading('${selected!["name"]} / ${path.isEmpty ? "All files" : path}'),
      div([
        input<String>(
          key: ValueKey(path),
          type: InputType.search,
          attributes: {
            'placeholder': 'Filter loaded files',
            'aria-label': 'Filter loaded files',
          },
          onInput: (value) => setState(() {
            filter = value;
            expanded = '';
          }),
        ),
        span([
          Component.text(
            '${matches.length} ${matches.length == 1 ? "item" : "items"}',
          ),
        ]),
      ], classes: 'filter'),
      if (preview.isNotEmpty) previewDialog(),
      if (writable)
        div([
          p([
            Component.text(
              'Drop files or folders here, or drop onto a folder in the list.',
            ),
          ]),
          input(
            id: 'files',
            key: ValueKey(path),
            type: InputType.file,
            attributes: {'multiple': '', 'aria-label': 'Files to upload'},
          ),
          actions([
            btn('Upload selected files', () => upload(path), primary: true),
          ]),
        ], classes: showUpload ? 'upload expanded' : 'upload'),
      if (matches.isEmpty)
        p([
          Component.text(
            filter.isEmpty
                ? 'This folder is empty.'
                : 'No matches in the loaded files.',
          ),
        ]),
      for (final item in matches) fileRow(item),
      if (cursor.isNotEmpty)
        btn('Load more', () => run(() => list(selected!, path, more: true))),
    ];
  }

  @override
  Component build(BuildContext context) {
    final sheet = themes[theme]![palette]!;
    return div(
      id: 'arcane-root',
      classes: '${sheet.themeClass} ${sheet.bodyClass ?? ""}',
      attributes: sheet.rootAttributes,
      [
        div([
          img(src: 'drive.png', width: 34, height: 34, alt: ''),
          strong([Component.text('r2Drive')]),
          button(
            [Component.text('Theme')],
            classes: 'theme-toggle',
            attributes: {'aria-expanded': showThemes.toString()},
            onClick: () => setState(() => showThemes = !showThemes),
          ),
          div([
            for (final name in themes.keys)
              btn(
                name,
                () => setState(() => apply(name)),
                primary: name == theme,
              ),
            select(
              key: ValueKey(theme),
              value: palette,
              attributes: {'aria-label': 'Palette'},
              onChange: (values) {
                if (values.isEmpty) return;
                web.window.localStorage.setItem('palette-$theme', values.first);
                setState(() => apply(theme));
              },
              [
                for (final name in themes[theme]!.keys)
                  option(value: name, selected: name == palette, [
                    Component.text(paletteLabel(name)),
                  ]),
              ],
            ),
            select(
              value: mode,
              attributes: {'aria-label': 'Appearance'},
              onChange: (values) {
                if (values.isEmpty) return;
                mode = values.first;
                web.window.localStorage.setItem('mode', mode);
                setState(() => apply(theme));
              },
              [
                for (final name in ['System', 'Dark', 'Light'])
                  option(value: name, selected: name == mode, [
                    Component.text(name),
                  ]),
              ],
            ),
          ], classes: showThemes ? 'themes expanded' : 'themes'),
          if (drives != null) btn('Lock', () => web.window.location.reload()),
        ], classes: 'bar'),
        if (busy || notice.isNotEmpty)
          div(
            [Component.text(busy ? 'Working…' : notice)],
            classes: 'notice',
            attributes: {'role': 'status'},
          ),
        div(
          drives == null
              ? login()
              : adding
              ? editor()
              : selected == null
              ? home()
              : files(),
          attributes: {if (canDrop) 'data-drop-path': path},
          classes: drives == null
              ? 'panel vault'
              : selected == null
              ? 'panel'
              : 'panel wide',
          key: ValueKey(
            drives == null
                ? 'login'
                : adding
                ? 'editor'
                : selected?['id'] ?? 'home',
          ),
        ),
      ],
    );
  }
}
