import '../widgets/instant_route.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import '../core/safe_delete.dart';
import '../core/utils.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../widgets/file_access_gate.dart';
import '../widgets/ui.dart';
import '../widgets/widgets.dart';

class RFile {
  final String path, name;
  final int size;
  final DateTime mod;
  RFile(this.path, this.name, this.size, this.mod);
}

/// Files of one category inside <downloadDir>/<category label>.
Future<List<RFile>> listReceived(String root, FileCategory c) async {
  final out = <RFile>[];
  try {
    final d = Directory(p.join(root, c.label));
    if (!await d.exists()) return out;
    await for (final e in d.list(followLinks: false)) {
      if (e is! File) continue;
      final n = p.basename(e.path);
      if (n.startsWith('.') || n.endsWith('.part')) continue;
      final st = await e.stat();
      out.add(RFile(e.path, n, st.size, st.modified));
    }
  } catch (_) {}
  out.sort((a, b) => b.mod.compareTo(a.mod));
  return out;
}

Future<void> openReceived(BuildContext context, String path) async {
  final r = await OpenFilex.open(path);
  if (r.type != ResultType.done && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r.message.isEmpty ? 'No app found to open this file' : r.message)));
  }
}

Future<bool> confirmDelete(BuildContext context, int n) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Delete $n file${n == 1 ? '' : 's'}?'),
      content: const Text('The file will be permanently removed from this device.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
      ],
    ),
  );
  return ok ?? false;
}

/// "Received" tab: one card per category with its file count.
class ReceivedScreen extends StatefulWidget {
  const ReceivedScreen({super.key});
  @override
  State<ReceivedScreen> createState() => _ReceivedScreenState();
}

class _ReceivedScreenState extends State<ReceivedScreen> with WidgetsBindingObserver {
  static const cats = [FileCategory.image, FileCategory.video, FileCategory.audio, FileCategory.document, FileCategory.apk, FileCategory.archive, FileCategory.other];
  final counts = <FileCategory, int>{};
  String _key = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _reload();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Re-scan whenever a transfer finishes (history grows) or the folder changes.
    final a = context.watch<AppState>();
    final k = '${a.downloadDir}|${a.history.length}';
    if (k != _key) {
      _key = k;
      _reload();
    }
  }

  Future<void> _reload() async {
    final root = context.read<AppState>().downloadDir;
    final res = {for (final c in cats) c: (await listReceived(root, c)).length};
    if (!mounted) return;
    setState(() {
      counts
        ..clear()
        ..addAll(res);
    });
  }

  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final total = counts.values.fold<int>(0, (x, y) => x + y);
    return Column(children: [
      ScreenHeader(
        'Received',
        subtitle: counts.isEmpty ? a.downloadDir : '$total file${total == 1 ? '' : 's'}  \u2022  ${a.downloadDir}',
        actions: [IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded), onPressed: _reload)],
      ),
      Expanded(
        child: FileAccessGate(
          child: counts.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : GridView.count(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                crossAxisCount: MediaQuery.of(context).size.width >= 720 ? 4 : 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.25,
                children: [
                  for (final c in cats)
                    SoftCard(
                      padding: const EdgeInsets.all(16),
                      onTap: () async {
                        await Navigator.push(context, InstantRoute(builder: (_) => ReceivedCategoryScreen(cat: c, root: a.downloadDir)));
                        _reload();
                      },
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        Row(children: [
                          IconBadge(c.icon, color: c.color, size: 46),
                        ]),
                        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(c.label, style: t.titleMedium),
                          const SizedBox(height: 2),
                          Text('${counts[c] ?? 0} file${counts[c] == 1 ? '' : 's'}', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                        ]),
                      ]),
                    ),
                ],
              ),
        ),
      ),
    ]);
  }
}

class ReceivedCategoryScreen extends StatefulWidget {
  final FileCategory cat;
  final String root;
  const ReceivedCategoryScreen({super.key, required this.cat, required this.root});
  @override
  State<ReceivedCategoryScreen> createState() => _ReceivedCategoryScreenState();
}

class _ReceivedCategoryScreenState extends State<ReceivedCategoryScreen> {
  List<RFile>? files;
  final sel = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await listReceived(widget.root, widget.cat);
    if (!mounted) return;
    setState(() {
      files = l;
      sel.removeWhere((s) => !l.any((f) => f.path == s));
    });
  }

  Future<void> _deleteSelected() async {
    if (!await confirmDelete(context, sel.length)) return;
    String? problem;
    for (final path in sel.toList()) {
      final err = await deleteFileSafe(path);
      if (err != null) problem = '${p.basename(path)}: $err';
    }
    sel.clear();
    await _load();
    if (problem != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not delete $problem')));
    }
  }

  int? _anchor; // last item picked, used as the start of a Shift range

  void _toggle(RFile f, int i) {
    setState(() {
      sel.contains(f.path) ? sel.remove(f.path) : sel.add(f.path);
      _anchor = i;
    });
  }

  void _tap(RFile f, int i) {
    final kb = HardwareKeyboard.instance;
    final ctrl = kb.isControlPressed || kb.isMetaPressed;
    final shift = kb.isShiftPressed;
    final all = files ?? const <RFile>[];
    if (shift && _anchor != null && _anchor! < all.length) {
      // Shift+click selects the whole range from the last picked item (Ctrl+Shift adds to the current selection).
      final a = _anchor!;
      setState(() {
        if (!ctrl) sel.clear();
        for (var k = a < i ? a : i; k <= (a < i ? i : a); k++) {
          sel.add(all[k].path);
        }
      });
    } else if (ctrl) {
      _toggle(f, i);
    } else if (sel.isNotEmpty) {
      _toggle(f, i);
    } else if (widget.cat == FileCategory.image) {
      Navigator.push(context, InstantRoute(builder: (_) => PhotoViewer(files: List.of(files!), index: i))).then((_) => _load());
    } else {
      openReceived(context, f.path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l = files;
    final selecting = sel.isNotEmpty;
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(sel.clear);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: selecting ? IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(sel.clear)) : null,
          title: Text(selecting ? '${sel.length} selected' : '${widget.cat.label} (${l?.length ?? 0})'),
          actions: [
            if (selecting) IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline_rounded), onPressed: _deleteSelected),
            const SizedBox(width: 12),
            if (l != null && l.isNotEmpty)
              IconButton(
                tooltip: 'Select all',
                icon: const Icon(Icons.select_all_rounded),
                onPressed: () => setState(() {
                  if (sel.length == l.length) {
                    sel.clear();
                  } else {
                    sel.addAll(l.map((f) => f.path));
                  }
                }),
              ),
              const SizedBox(width: 12),
          ],
        ),
        body: l == null
            ? const Center(child: CircularProgressIndicator())
            : l.isEmpty
                ? EmptyState(widget.cat.icon, 'No ${widget.cat.label.toLowerCase()} received yet')
                : RefreshIndicator(
                    onRefresh: _load,
                    child: widget.cat == FileCategory.image
                        ? GridView.builder(
                            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 140, mainAxisSpacing: 8, crossAxisSpacing: 8),
                            itemCount: l.length,
                            itemBuilder: (_, i) {
                              final f = l[i];
                              final on = sel.contains(f.path);
                              return GestureDetector(
                                onTap: () => _tap(f, i),
                                onLongPress: () => setState(() {
                                  sel.add(f.path);
                                  _anchor = i;
                                }),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(14),
                                  child: Stack(fit: StackFit.expand, children: [
                                    Image.file(File(f.path), fit: BoxFit.cover, cacheWidth: 300, errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.black12, child: Icon(Icons.broken_image_outlined))),
                                    if (on) ColoredBox(color: cs.primary.withOpacity(0.35)),
                                    if (selecting) Positioned(top: 6, right: 6, child: SelectMark(on)),
                                  ]),
                                ),
                              );
                            },
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                            itemCount: l.length,
                            itemBuilder: (_, i) {
                              final f = l[i];
                              final on = sel.contains(f.path);
                              return ListTile(
                                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                                selected: on,
                                leading: on ? const IconBadge(Icons.check_rounded, solid: true, size: 48) : FileThumb(name: f.name, path: f.path),
                                title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text('${fmtBytes(f.size)}  •  ${DateFormat('MMM d, yyyy HH:mm').format(f.mod)}'),
                                trailing: selecting
                                    ? null
                                    : IconButton(
                                        tooltip: 'Delete',
                                        icon: const Icon(Icons.delete_outline_rounded),
                                        onPressed: () async {
                                          if (await confirmDelete(context, 1)) {
                                            final err = await deleteFileSafe(f.path);
                                            if (err != null && context.mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not delete ${f.name}: $err')));
                                            }
                                            _load();
                                          }
                                        },
                                      ),
                                onTap: () => _tap(f, i),
                                onLongPress: () => setState(() {
                                  sel.add(f.path);
                                  _anchor = i;
                                }),
                              );
                            },
                          ),
                  ),
      ),
    );
  }
}

/// Full-screen swipeable photo gallery with pinch-to-zoom.
class PhotoViewer extends StatefulWidget {
  final List<RFile> files;
  final int index;
  const PhotoViewer({super.key, required this.files, required this.index});
  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late final PageController pc = PageController(initialPage: widget.index);
  late int cur = widget.index;

  @override
  void dispose() {
    pc.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    final f = widget.files[cur];
    if (!await confirmDelete(context, 1)) return;
    final err = await deleteFileSafe(f.path);
    if (!mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not delete ${f.name}: $err')));
      return;
    }
    if (widget.files.length == 1) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      widget.files.removeAt(cur);
      if (cur >= widget.files.length) cur = widget.files.length - 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    final files = widget.files;
    final f = files[cur];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black54,
        surfaceTintColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: Text('${cur + 1} / ${files.length}', style: const TextStyle(fontSize: 16)),
        actions: [
          IconButton(tooltip: 'Open with', icon: const Icon(Icons.open_in_new_rounded), onPressed: () => openReceived(context, f.path)),
          const SizedBox(width: 12),
          IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline_rounded), onPressed: _delete),
          const SizedBox(width: 12),
        ],
      ),
      extendBodyBehindAppBar: true,
      body: PageView.builder(
        controller: pc,
        itemCount: files.length,
        onPageChanged: (i) => setState(() => cur = i),
        itemBuilder: (_, i) => InteractiveViewer(
          maxScale: 5,
          child: Center(child: Image.file(File(files[i].path), fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 64))),
        ),
      ),
      bottomNavigationBar: Container(
        color: Colors.black54,
        padding: const EdgeInsets.all(12),
        child: SafeArea(top: false, child: Text('${f.name}  •  ${fmtBytes(f.size)}', maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70))),
      ),
    );
  }
}
