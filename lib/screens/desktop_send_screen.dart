import '../widgets/instant_route.dart';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import '../core/utils.dart';
import '../models/models.dart';
import '../services/media_thumbs.dart';
import '../state/app_state.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';
import '../widgets/widgets.dart';
import 'devices_screen.dart';

/// Windows send screen: native Explorer dialog, drag & drop, folder shortcuts,
/// mouse + keyboard selection (click, Ctrl+click, Shift+click, Ctrl+A, Delete).
class DesktopSendScreen extends StatefulWidget {
  const DesktopSendScreen({super.key});
  @override
  State<DesktopSendScreen> createState() => _DesktopSendScreenState();
}

class _DesktopSendScreenState extends State<DesktopSendScreen> {
  bool dragging = false;
  final Set<String> hl = {}; // highlighted rows (for remove / preview)
  int? anchor;
  PickedFile? focused;

  String? _folder(String name) {
    final home = Platform.environment['USERPROFILE'];
    if (home == null) return null;
    final c = [p.join(home, name), p.join(home, 'OneDrive', name)];
    for (final d in c) {
      if (Directory(d).existsSync()) return d;
    }
    return null;
  }

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m), behavior: SnackBarBehavior.floating, width: 420));

  Future<void> _browse([String? dir]) async {
    final a = context.read<AppState>();
    final dup = await a.pickNative(initialDir: dir);
    if (dup != null && dup > 0) _toast('$dup duplicate file(s) skipped');
  }

  Future<void> _dropped(Iterable<String> paths) async {
    final a = context.read<AppState>();
    final before = a.files.length;
    final dup = await a.addPaths(paths);
    final added = a.files.length - before;
    if (mounted) _toast('Added $added file(s)${dup > 0 ? ' \u2022 $dup duplicate(s) skipped' : ''}');
  }

  void _click(int i, List<PickedFile> l) {
    final ctrl = HardwareKeyboard.instance.isControlPressed;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    setState(() {
      focused = l[i];
      if (shift && anchor != null) {
        if (!ctrl) hl.clear();
        for (var j = min(anchor!, i); j <= max(anchor!, i); j++) {
          hl.add(l[j].path);
        }
      } else if (ctrl) {
        hl.contains(l[i].path) ? hl.remove(l[i].path) : hl.add(l[i].path);
        anchor = i;
      } else {
        hl
          ..clear()
          ..add(l[i].path);
        anchor = i;
      }
    });
  }

  void _removeHl() {
    context.read<AppState>().removePaths(Set.of(hl));
    setState(() {
      hl.clear();
      focused = null;
      anchor = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final files = a.files;
    final total = files.fold<int>(0, (s, f) => s + f.size);

    final shortcuts = <(IconData, String, String?)>[
      (Icons.desktop_windows_rounded, 'Desktop', _folder('Desktop')),
      (Icons.download_rounded, 'Downloads', _folder('Downloads')),
      (Icons.description_rounded, 'Documents', _folder('Documents')),
      (Icons.image_rounded, 'Pictures', _folder('Pictures')),
      (Icons.movie_rounded, 'Videos', _folder('Videos')),
      (Icons.music_note_rounded, 'Music', _folder('Music')),
    ];

    final dropZone = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: dragging ? cs.primary.withOpacity(0.12) : cs.primary.withOpacity(0.04),
        borderRadius: BorderRadius.circular(Brand.radiusLg),
        border: Border.all(color: dragging ? cs.primary : cs.primary.withOpacity(0.3), width: dragging ? 2.5 : 1.5),
      ),
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          AnimatedScale(
            scale: dragging ? 1.12 : 1,
            duration: const Duration(milliseconds: 200),
            child: IconBadge(dragging ? Icons.file_download_rounded : Icons.upload_file_rounded, size: 92),
          ),
          const SizedBox(height: 20),
          Text(dragging ? 'Drop to add' : 'Drag & drop files or folders here', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 6),
          Text('from Windows Explorer \u2014 or browse below', style: TextStyle(color: cs.onSurfaceVariant)),
          const SizedBox(height: 20),
          FilledButton.icon(onPressed: _browse, icon: const Icon(Icons.folder_open_rounded), label: const Text('Browse files\u2026')),
        ]),
      ),
    );

    Widget list() => Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
            child: Row(children: [
              Expanded(
                child: Text('${files.length} file(s)  \u2022  ${fmtBytes(total)}',
                    style: Theme.of(context).textTheme.titleSmall),
              ),
              TextButton.icon(onPressed: _browse, icon: const Icon(Icons.add_rounded), label: const Text('Add more')),
              TextButton.icon(onPressed: hl.isEmpty ? null : _removeHl, icon: const Icon(Icons.remove_circle_outline), label: const Text('Remove selected')),
              TextButton.icon(
                onPressed: () {
                  a.clearAll();
                  setState(() {
                    hl.clear();
                    focused = null;
                  });
                },
                icon: const Icon(Icons.delete_sweep_outlined),
                label: const Text('Clear all'),
              ),
            ]),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: files.length,
              itemBuilder: (_, i) {
                final f = files[i];
                final sel = hl.contains(f.path);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: sel ? cs.primaryContainer : cs.surfaceContainer,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(color: sel ? cs.primary.withOpacity(0.6) : cs.outlineVariant),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => _click(i, files),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        child: Row(children: [
                          FileThumb(name: f.name, path: f.path, size: 44),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                              Text(p.dirname(f.path), maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                            ]),
                          ),
                          const SizedBox(width: 8),
                          StatusPill(p.extension(f.name).isEmpty ? 'FILE' : p.extension(f.name).substring(1).toUpperCase(), color: f.category.color),
                          SizedBox(width: 84, child: Text(fmtBytes(f.size), textAlign: TextAlign.right, style: Theme.of(context).textTheme.labelLarge)),
                          IconButton(
                            tooltip: 'Remove',
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () {
                              a.removePaths({f.path});
                              setState(() => hl.remove(f.path));
                            },
                          ),
                        ]),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ]);

    Widget preview() {
      final f = focused;
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: f == null
              ? const EmptyState(Icons.preview_rounded, 'Click a file to preview')
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        color: f.category.color.withOpacity(0.10),
                        width: double.infinity,
                        child: f.category == FileCategory.image
                            ? Image.file(File(f.path), fit: BoxFit.contain, cacheWidth: 900, errorBuilder: (_, __, ___) => Icon(f.category.icon, size: 72, color: f.category.color))
                            : f.name.toLowerCase().endsWith('.exe')
                                ? FutureBuilder<Uint8List?>(
                                    key: ValueKey(f.path),
                                    future: MediaThumbs.get(f.path, video: false, appIcon: true, size: 256),
                                    builder: (_, snap) => Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                                      snap.data != null
                                          ? SizedBox(width: 112, height: 112, child: Image.memory(snap.data!, fit: BoxFit.contain, gaplessPlayback: true))
                                          : Icon(f.category.icon, size: 72, color: f.category.color),
                                      const SizedBox(height: 8),
                                      Text('Application', style: TextStyle(color: f.category.color)),
                                    ]),
                                  )
                            : docStyleOf(f.name) != null
                                ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                                    DocBadge(docStyleOf(f.name)!, size: 120),
                                    const SizedBox(height: 10),
                                    Text(f.category.label, style: TextStyle(color: docStyleOf(f.name)!.color)),
                                  ])
                            : (f.category == FileCategory.video || f.category == FileCategory.audio) && MediaThumbs.supported
                                ? FutureBuilder<Uint8List?>(
                                    key: ValueKey(f.path),
                                    future: MediaThumbs.get(f.path, video: f.category == FileCategory.video, size: 512),
                                    builder: (_, snap) => snap.data != null
                                        ? Stack(alignment: Alignment.center, children: [
                                            Positioned.fill(child: Image.memory(snap.data!, fit: BoxFit.contain, gaplessPlayback: true)),
                                            if (f.category == FileCategory.video)
                                              const Icon(Icons.play_circle_fill_rounded, size: 64, color: Colors.white70),
                                          ])
                                        : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                                            Icon(f.category == FileCategory.video ? Icons.play_circle_fill_rounded : f.category.icon, size: 72, color: f.category.color),
                                            const SizedBox(height: 8),
                                            Text(f.category.label, style: TextStyle(color: f.category.color)),
                                          ]),
                                  )
                            : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                                Icon(f.category == FileCategory.video ? Icons.play_circle_fill_rounded : f.category.icon, size: 72, color: f.category.color),
                                const SizedBox(height: 8),
                                Text(f.category.label, style: TextStyle(color: f.category.color)),
                              ]),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall),
                  Text('${p.extension(f.name).isEmpty ? 'No extension' : p.extension(f.name)}  \u2022  ${fmtBytes(f.size)}', style: TextStyle(color: cs.onSurfaceVariant)),
                ]),
        ),
      );
    }

    return Focus(
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is! KeyDownEvent) return KeyEventResult.ignored;
        if (e.logicalKey == LogicalKeyboardKey.delete && hl.isNotEmpty) {
          _removeHl();
          return KeyEventResult.handled;
        }
        if (e.logicalKey == LogicalKeyboardKey.keyA && HardwareKeyboard.instance.isControlPressed) {
          setState(() => hl.addAll(files.map((f) => f.path)));
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: DropTarget(
        onDragEntered: (_) => setState(() => dragging = true),
        onDragExited: (_) => setState(() => dragging = false),
        onDragDone: (d) {
          setState(() => dragging = false);
          _dropped(d.files.map((f) => f.path));
        },
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Send files', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 2),
            Text('Add files, then pick a nearby device', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 14),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final s in shortcuts)
                ActionChip(
                  avatar: Icon(s.$1, size: 18),
                  label: Text(s.$2),
                  onPressed: s.$3 == null ? null : () => _browse(s.$3),
                ),
            ]),
            const SizedBox(height: 16),
            Expanded(
              child: files.isEmpty
                  ? dropZone
                  : Stack(children: [
                      Row(children: [
                        Expanded(flex: 3, child: list()),
                        if (MediaQuery.of(context).size.width > 1000) ...[const SizedBox(width: 16), Expanded(flex: 2, child: preview())],
                      ]),
                      if (dragging) Positioned.fill(child: dropZone),
                    ]),
            ),
            if (files.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(children: [
                Text('Tip: Ctrl/Shift+click to multi-select \u2022 Ctrl+A \u2022 Delete', style: TextStyle(color: cs.onSurfaceVariant)),
                const Spacer(),
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size(200, 52)),
                  onPressed: () => Navigator.push(context, InstantRoute(builder: (_) => const DevicesScreen())),
                  icon: const Icon(Icons.arrow_forward_rounded),
                  label: const Text('Continue'),
                ),
              ]),
            ],
          ]),
        ),
      ),
    );
  }
}
