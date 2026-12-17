part of 'main.dart';

typedef _Destination = (Connection, String);
typedef _Dragged = (Connection, List<Json>);

// Leave touch scrolling and long-press selection to the list and grid.
class _FileDrag extends Draggable<_Dragged> {
  const _FileDrag({
    required super.data,
    required super.feedback,
    required super.child,
  }) : super(
         maxSimultaneousDrags: 1,
         dragAnchorStrategy: pointerDragAnchorStrategy,
       );

  @override
  ImmediateMultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) => ImmediateMultiDragGestureRecognizer(
    supportedDevices: const {PointerDeviceKind.mouse},
  )..onStart = onStart;
}

extension _Drops on _HomeState {
  String? dropProblem(Connection drive) {
    if (!drives.contains(drive) || offline(drive)) {
      return 'Connect this drive first.';
    }
    if (drive.sample) return 'The sample drive is read only.';
    if (drive.readOnly) return 'Read only. Use Drive options → Enable writes.';
    if (changing.contains(drive.id) || engine.busy.contains(drive.id)) {
      return 'Wait for this drive to be ready.';
    }
    return null;
  }

  String dropName(_Destination dest) =>
      dest.$2.isEmpty ? dest.$1.name : '${dest.$1.name} / ${dest.$2}';

  // desktop_drop sends every native event to every registered target. Hit
  // test once so a folder and its surrounding listing never both enqueue.
  _Destination? destinationAt(Offset position) {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return null;
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      position,
      View.of(context).viewId,
    );
    for (final entry in result.path) {
      final box = entry.target;
      if (box is RenderMetaData && box.metaData is _Destination) {
        return box.metaData as _Destination;
      }
    }
    return null;
  }

  void showDestination(_Destination? dest) {
    if (hover == dest) return;
    hover = dest;
    repaint();
  }

  Widget desktopDrops(Widget content) {
    final dest = hover;
    final problem = dest == null ? null : dropProblem(dest.$1);
    void update(DropEventDetails event) =>
        showDestination(destinationAt(event.globalPosition));
    return DropTarget(
      onDragEntered: update,
      onDragUpdated: update,
      onDragExited: (_) => showDestination(null),
      onDragDone: (event) {
        final target = destinationAt(event.globalPosition);
        showDestination(null);
        if (target == null) return;
        upload(event.files.map((f) => f.path).toList(), target);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          content,
          if (dest != null)
            Positioned(
              bottom: 16,
              left: 12,
              right: 12,
              child: IgnorePointer(
                child: Center(
                  child: Material(
                    elevation: 5,
                    borderRadius: BorderRadius.circular(curve),
                    color: problem == null ? colors.primary : colors.error,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            problem == null
                                ? Icons.file_upload_outlined
                                : Icons.lock_outline,
                            color: problem == null
                                ? colors.onPrimary
                                : colors.onError,
                            size: 21,
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              problem ?? 'Upload to ${dropName(dest)}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: problem == null
                                    ? colors.onPrimary
                                    : colors.onError,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget dropZone(Connection drive, String folder, Widget content) {
    final dest = (drive, folder);
    return MetaData(
      metaData: dest,
      behavior: HitTestBehavior.translucent,
      child: DragTarget<_Dragged>(
        onAcceptWithDetails: (details) => place(details.data, dest),
        builder: (context, candidates, _) {
          final over = candidates.isNotEmpty || hover == dest;
          final tone = dropProblem(drive) == null
              ? colors.primary
              : colors.error;
          return DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              color: over ? tone.withValues(alpha: .12) : null,
              border: over ? Border.all(color: tone, width: 2) : null,
              borderRadius: BorderRadius.circular(curve),
            ),
            child: content,
          );
        },
      ),
    );
  }

  Widget dragItem(Json row, List<Json> rows, Widget content) {
    final drive = current!;
    final name = rows.length == 1
        ? row['Name'] as String
        : '${rows.length} items';
    return _FileDrag(
      data: (drive, rows),
      feedback: Transform.translate(
        offset: const Offset(12, 12),
        child: Material(
          elevation: 5,
          color: colors.secondaryContainer,
          borderRadius: BorderRadius.circular(curve),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 240),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colors.onSecondaryContainer),
            ),
          ),
        ),
      ),
      child: row['IsDir'] == true
          ? dropZone(drive, row['Path'], content)
          : content,
    );
  }

  void place(_Dragged source, _Destination dest) => guard(() async {
    final (from, rows) = source;
    final (to, folder) = dest;
    final problem = dropProblem(to);
    if (problem != null) throw EngineError(problem);
    if (!drives.contains(from) || offline(from)) {
      throw EngineError('Connect the source drive first.');
    }
    final requests = [
      for (final item in rows)
        TransferRequest(
          from,
          item['Path'],
          to,
          child(folder, item['Name']),
          directory: item['IsDir'],
        ),
    ];
    final canMove =
        !from.readOnly &&
        (from == to ||
            !engine.mounts.containsKey(from.id) &&
                !engine.mounts.containsKey(to.id));
    queue.validate(requests);
    final move = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(
          rows.length == 1 ? rows.first['Name'] : '${rows.length} items',
        ),
        content: Text(
          'To ${dropName(dest)}\n\n${canMove ? "Move removes the originals. Copy keeps them." : "Copy keeps the originals on the source drive."}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          if (canMove)
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Move here'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Copy here'),
          ),
        ],
      ),
    );
    if (move == null || !mounted) return;
    queue.enqueue(
      move
          ? [
              for (final r in requests)
                TransferRequest(
                  from,
                  r.source,
                  to,
                  r.target,
                  directory: r.directory,
                  move: true,
                ),
            ]
          : requests,
    );
    transfers = true;
    repaint();
  });
}
