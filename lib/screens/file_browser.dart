import '../widgets/instant_route.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import '../core/utils.dart';
import '../models/models.dart';
import '../services/device_library.dart';
import '../state/app_state.dart';
import '../widgets/ui.dart';
import '../widgets/widgets.dart';

/// "Files" tab: storage cards + Documents / Ebooks / Apks / Archives / Big files.
class FilesTab extends StatelessWidget {
  final String query;
  const FilesTab({super.key, required this.query});

  @override
  Widget build(BuildContext context) {
    final lib = context.watch<AppState>().library;
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;

    if (query.trim().isNotEmpty) {
      final q = query.toLowerCase();
      final seen = <String>{};
      final hits = <LibItem>[
        for (final c in LibCat.values)
          for (final i in lib.of(c))
            if (i.name.toLowerCase().contains(q) && seen.add(i.path)) i,
      ];
      if (hits.isEmpty) return const EmptyState(Icons.search_off_rounded, 'No matching files');
      return FileList(items: hits.take(300).toList());
    }

    Widget storage(StorageRoot r) {
      final frac = r.total == 0 ? 0.0 : r.used / r.total;
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        child: SoftCard(
          onTap: () => Navigator.push(context, InstantRoute(builder: (_) => FolderScreen(path: r.path, title: r.label, rootPath: r.path))),
          child: Row(children: [
            IconBadge(r.label == 'SD Card' ? Icons.sd_card_rounded : Icons.smartphone_rounded, size: 56),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(r.label, style: t.titleMedium),
                if (r.total > 0) ...[
                  const SizedBox(height: 4),
                  Text('${fmtBytes(r.used)} / ${fmtBytes(r.total)}', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  const SizedBox(height: 10),
                  ClipRRect(borderRadius: BorderRadius.circular(99), child: LinearProgressIndicator(value: frac, minHeight: 6)),
                ],
              ]),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
          ]),
        ),
      );
    }

    Widget cat(LibCat c, String title, String sub, IconData icon, Color color) {
      final n = lib.of(c).length;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        child: SoftCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          onTap: () => Navigator.push(context, InstantRoute(builder: (_) => CategoryScreen(cat: c, title: title))),
          child: Row(children: [
            IconBadge(icon, color: color, solid: true, size: 48),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('$title ($n)', style: t.titleSmall),
                const SizedBox(height: 2),
                Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ]),
            ),
            Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
          ]),
        ),
      );
    }

    return ListView(children: [
      for (final r in lib.roots) storage(r),
      const SizedBox(height: 6),
      cat(LibCat.documents, 'Documents', 'Includes Word, PPT, Excel, WPS, etc.', Icons.description_rounded, const Color(0xFF2563EB)),
      cat(LibCat.ebooks, 'Ebooks', 'Includes .umd, .ebk, .txt, .chm, etc.', Icons.menu_book_rounded, const Color(0xFF2563EB)),
      cat(LibCat.apks, 'Apks', 'Includes .apk files', Icons.android_rounded, const Color(0xFF2563EB)),
      cat(LibCat.archives, 'Archives', 'Includes .7z, .rar, .zip, .iso, etc.', Icons.folder_zip_rounded, const Color(0xFF2563EB)),
      cat(LibCat.big, 'Big files', 'Includes files > 100 MB', Icons.folder_rounded, const Color(0xFF2563EB)),
      const SizedBox(height: 12),
    ]);
  }
}

/// Plain list of files with checkboxes (used for categories, music, videos, search).
class FileList extends StatelessWidget {
  final List<LibItem> items;
  const FileList({super.key, required this.items});

  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    return ListView.builder(
      itemExtent: 64,
      itemCount: items.length,
      itemBuilder: (_, i) {
        final f = items[i];
        final on = a.isPicked(f.path);
        return CheckboxListTile(
          value: on,
          onChanged: (_) => a.togglePick(f.path, f.name, f.size),
          secondary: FileThumb(name: f.name, path: f.path, size: 42),
          title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(fmtBytes(f.size)),
        );
      },
    );
  }
}

class CategoryScreen extends StatelessWidget {
  final LibCat cat;
  final String title;
  const CategoryScreen({super.key, required this.cat, required this.title});

  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final items = a.library.of(cat);
    return Scaffold(
      appBar: AppBar(title: Text('$title (${items.length})'), actions: [
        TextButton(
          onPressed: () {
            final all = items.every((f) => a.isPicked(f.path));
            for (final f in items) {
              if (all == a.isPicked(f.path)) a.togglePick(f.path, f.name, f.size);
            }
          },
          child: const Text('All'),
        ),
      ]),
      body: items.isEmpty ? EmptyState(Icons.folder_open_rounded, 'No $title found') : FileList(items: items),
      bottomNavigationBar: const SelectionBar(),
    );
  }
}

/// Folder browser for a storage root.
class FolderScreen extends StatefulWidget {
  final String path, title, rootPath;
  const FolderScreen({super.key, required this.path, required this.title, required this.rootPath});
  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends State<FolderScreen> {
  late Future<List<FileSystemEntity>> future = _load();

  Future<List<FileSystemEntity>> _load() async {
    final l = <FileSystemEntity>[];
    try {
      await for (final e in Directory(widget.path).list(followLinks: false)) {
        if (!p.basename(e.path).startsWith('.') && (e is Directory || e is File)) l.add(e);
      }
    } catch (_) {}
    l.sort((a, b) {
      if ((a is Directory) != (b is Directory)) return a is Directory ? -1 : 1;
      return p.basename(a.path).toLowerCase().compareTo(p.basename(b.path).toLowerCase());
    });
    return l;
  }

  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final isRoot = widget.path == widget.rootPath;
    return Scaffold(
      appBar: AppBar(title: Text(isRoot ? widget.title : p.basename(widget.path))),
      body: FutureBuilder<List<FileSystemEntity>>(
        future: future,
        builder: (_, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final l = snap.data!;
          if (l.isEmpty) return const EmptyState(Icons.folder_open_rounded, 'Empty folder');
          return ListView.builder(
            itemCount: l.length,
            itemBuilder: (_, i) {
              final e = l[i];
              final name = p.basename(e.path);
              if (e is Directory) {
                return ListTile(
                  leading: const Icon(Icons.folder_rounded, size: 40, color: Color(0xFF2563EB)),
                  title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(context, InstantRoute(builder: (_) => FolderScreen(path: e.path, title: widget.title, rootPath: widget.rootPath))),
                );
              }
              int size = 0;
              try {
                size = (e as File).lengthSync();
              } catch (_) {}
              return CheckboxListTile(
                value: a.isPicked(e.path),
                onChanged: (_) => a.togglePick(e.path, name, size),
                secondary: FileThumb(name: name, path: e.path, size: 42),
                title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(fmtBytes(size)),
              );
            },
          );
        },
      ),
      bottomNavigationBar: const SelectionBar(),
    );
  }
}

/// Bottom bar: selected chips + count + Continue. Reused by the send screen and sub-screens.
class SelectionBar extends StatelessWidget {
  final VoidCallback? onContinue;
  const SelectionBar({super.key, this.onContinue});

  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final sel = a.files.where((f) => a.checked.contains(f.path)).toList();
    if (sel.isEmpty) return const SizedBox.shrink();
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(top: BorderSide(color: cs.outlineVariant)),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 16, offset: const Offset(0, -4))],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              height: 40,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final f in sel)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InputChip(
                      avatar: Icon(f.category.icon, size: 16, color: f.category.color),
                      label: SizedBox(width: 90, child: Text(f.name, overflow: TextOverflow.ellipsis)),
                      onDeleted: () => a.togglePick(f.path, f.name, f.size),
                    ),
                  ),
              ]),
            ),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${sel.length} selected', style: Theme.of(context).textTheme.titleSmall),
                  Text(fmtBytes(a.checkedSize), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
              FilledButton.icon(
                onPressed: onContinue ?? () => Navigator.of(context).popUntil((r) => r.isFirst),
                icon: Icon(onContinue == null ? Icons.check_rounded : Icons.arrow_forward_rounded),
                label: Text(onContinue == null ? 'Done' : 'Continue'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
