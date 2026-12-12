import '../widgets/instant_route.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/utils.dart';
import '../core/wifi_gate.dart';
import '../services/device_library.dart';
import '../state/app_state.dart';
import '../widgets/ui.dart';
import '../widgets/widgets.dart';
import 'devices_screen.dart';
import 'file_browser.dart';

class SendScreen extends StatefulWidget {
  const SendScreen({super.key});
  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> with WidgetsBindingObserver {
  String query = '';
  Timer? _poll;
  late DeviceLibrary _lib;
  bool _wasDenied = false;

  /// Android: once the user grants file access from this page, send them to the Home tab.
  void _onLibraryChanged() {
    if (!mounted) return;
    // AppState does not forward library changes, so rebuild here (e.g. after Rescan finishes).
    setState(() {});
    if (!Platform.isAndroid) return;
    if (_lib.checked && !_lib.access && !_lib.nativeMissing) {
      _wasDenied = true;
    } else if (_lib.access && _wasDenied) {
      _wasDenied = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.read<AppState>().tab = 0;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lib = context.read<AppState>().library;
    _wasDenied = _lib.checked && !_lib.access && !_lib.nativeMissing;
    _lib.addListener(_onLibraryChanged);
    // While access is missing, keep re-checking so the prompt disappears by itself once granted.
    _poll = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final lib = context.read<AppState>().library;
      if (!lib.access || lib.nativeMissing) lib.init();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AppState>().library.init();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _lib.removeListener(_onLibraryChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The user may have just granted access in system settings.
    if (state == AppLifecycleState.resumed && mounted) context.read<AppState>().library.init();
  }

  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final lib = a.library;
    final cs = Theme.of(context).colorScheme;

    Widget body;
    if (!lib.checked) {
      body = const Center(child: CircularProgressIndicator());
    } else if (lib.nativeMissing) {
      body = const EmptyState(Icons.build_circle_outlined,
          'Android helper not installed.\nReplace MainActivity.kt with the provided file,\nthen rebuild the app.');
    } else if (!lib.access) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const IconBadge(Icons.folder_open_rounded, size: 76),
            const SizedBox(height: 18),
            Text('Allow file access to browse your photos, videos, music, apps and files.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
            const SizedBox(height: 20),
            FilledButton(onPressed: lib.requestAccess, child: const Text('Allow access')),
          ]),
        ),
      );
    } else if (!lib.loaded) {
      body = const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SizedBox(height: 12), Text('Scanning storage…')]));
    } else {
      body = TabBarView(children: [
        _PhotosTab(query: query),
        _ListTab(cat: LibCat.videos, query: query),
        _ListTab(cat: LibCat.music, query: query),
        _AppsTab(query: query),
        FilesTab(query: query),
      ]);
    }

    return DefaultTabController(
      length: 5,
      child: Column(children: [
        const ScreenHeader('Send', subtitle: 'Choose what you want to share', padding: EdgeInsets.fromLTRB(20, 20, 20, 8)),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
          child: Row(children: [
            Expanded(child: SearchBar(hintText: 'Search local files', leading: Icon(Icons.search_rounded, color: cs.onSurfaceVariant), onChanged: (v) => setState(() => query = v))),
            IconButton(tooltip: 'Rescan', icon: const Icon(Icons.refresh_rounded), onPressed: lib.access ? () => lib.init(force: true) : null),
          ]),
        ),
        TabBar(
          isScrollable: false,
          indicatorSize: TabBarIndicatorSize.label,
          indicatorWeight: 3,
          indicatorColor: cs.primary,
          labelColor: cs.primary,
          unselectedLabelColor: cs.onSurfaceVariant,
          dividerColor: cs.outlineVariant,
          labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
          unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 12),
          tabs: const [
          Tab(text: 'Photos'),
          Tab(text: 'Videos'),
          Tab(text: 'Music'),
          Tab(text: 'Apps'),
          Tab(text: 'Files'),
        ]),
        if (lib.loading && lib.loaded) const LinearProgressIndicator(minHeight: 2),
        Expanded(child: body),
        SelectionBar(
          onContinue: () async {
            final nav = Navigator.of(context);
            if (!await ensureWifiOrAsk(context, 'find nearby devices and send files')) return;
            nav.push(InstantRoute(builder: (_) => const DevicesScreen()));
          },
        ),
      ]),
    );
  }
}

class _PhotosTab extends StatelessWidget {
  final String query;
  const _PhotosTab({required this.query});
  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final q = query.toLowerCase();
    final items = a.library.of(LibCat.photos).where((f) => f.name.toLowerCase().contains(q)).toList();
    if (items.isEmpty) return const EmptyState(Icons.photo_outlined, 'No photos found');
    return GridView.builder(
      padding: const EdgeInsets.all(10),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 6, crossAxisSpacing: 6),
      itemCount: items.length,
      itemBuilder: (_, i) {
        final f = items[i];
        final on = a.isPicked(f.path);
        return GestureDetector(
          onTap: () => a.togglePick(f.path, f.name, f.size),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Stack(fit: StackFit.expand, children: [
              Image.file(File(f.path), fit: BoxFit.cover, cacheWidth: 240, errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.black12, child: Icon(Icons.broken_image_outlined))),
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                color: on ? Theme.of(context).colorScheme.primary.withOpacity(0.35) : Colors.transparent,
              ),
              Positioned(top: 6, right: 6, child: SelectMark(on)),
            ]),
          ),
        );
      },
    );
  }
}

class _ListTab extends StatelessWidget {
  final LibCat cat;
  final String query;
  const _ListTab({required this.cat, required this.query});
  @override
  Widget build(BuildContext context) {
    final lib = context.watch<AppState>().library;
    final q = query.toLowerCase();
    final items = lib.of(cat).where((f) => f.name.toLowerCase().contains(q)).toList();
    if (items.isEmpty) return EmptyState(cat == LibCat.music ? Icons.music_note_outlined : Icons.videocam_outlined, 'No ${cat.name} found');
    return FileList(items: items);
  }
}

class _AppsTab extends StatelessWidget {
  final String query;
  const _AppsTab({required this.query});
  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final apps = a.library.apps;
    if (apps == null) return const Center(child: CircularProgressIndicator());
    final q = query.toLowerCase();
    final l = apps.where((x) => x.name.toLowerCase().contains(q)).toList();
    if (l.isEmpty) return const EmptyState(Icons.apps_rounded, 'No apps found');
    return GridView.builder(
      padding: const EdgeInsets.all(10),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 6, crossAxisSpacing: 6, childAspectRatio: 0.85),
      itemCount: l.length,
      itemBuilder: (_, i) {
        final app = l[i];
        final on = a.isPicked(app.apk);
        final cs = Theme.of(context).colorScheme;
        return GestureDetector(
          onTap: () => a.togglePick(app.apk, app.fileName, app.size),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Stack(fit: StackFit.expand, children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                color: on ? cs.primary.withOpacity(0.18) : cs.surfaceContainerHighest.withOpacity(0.5),
                padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  SizedBox(
                    width: 52, height: 52,
                    child: app.icon != null ? Image.memory(app.icon!, gaplessPlayback: true) : Icon(Icons.android_rounded, size: 40, color: cs.primary),
                  ),
                  const SizedBox(height: 8),
                  Text(app.name, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelMedium),
                  Text(fmtBytes(app.size), maxLines: 1, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
              Positioned(top: 6, right: 6, child: SelectMark(on)),
            ]),
          ),
        );
      },
    );
  }
}