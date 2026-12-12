import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum LibCat { photos, videos, music, documents, ebooks, apks, archives, big }

class LibItem {
  final String path, name;
  final int size, mod;
  LibItem(this.path, this.size, this.mod) : name = p.basename(path);
}

class StorageRoot {
  final String label, path;
  final int total, used; // bytes, 0 when unknown
  const StorageRoot(this.label, this.path, this.total, this.used);
}

class AppEntry {
  final String name, package, apk;
  final int size;
  final Uint8List? icon;
  const AppEntry(this.name, this.package, this.apk, this.size, this.icon);
  /// File name used when sending the APK.
  String get fileName => '${name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')}.apk';
}

const _bigBytes = 100 * 1024 * 1024;

final _extMap = <String, LibCat>{
  for (final e in ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic', 'heif']) e: LibCat.photos,
  for (final e in ['mp4', 'mkv', 'mov', 'avi', 'webm', '3gp', 'flv', 'm4v']) e: LibCat.videos,
  for (final e in ['mp3', 'wav', 'aac', 'flac', 'm4a', 'ogg', 'opus', 'wma', 'amr']) e: LibCat.music,
  for (final e in ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'csv', 'rtf', 'odt', 'ods', 'odp', 'wps']) e: LibCat.documents,
  for (final e in ['epub', 'mobi', 'azw', 'azw3', 'djvu', 'fb2', 'chm', 'umd', 'ebk', 'txt']) e: LibCat.ebooks,
  for (final e in ['apk', 'xapk', 'apks']) e: LibCat.apks,
  for (final e in ['zip', 'rar', '7z', 'tar', 'gz', 'bz2', 'iso']) e: LibCat.archives,
};

/// Runs in a background isolate: walks every root once and buckets files by category.
Map<String, List<List<Object>>> _scanRoots(List<String> roots) {
  final out = <String, List<List<Object>>>{for (final c in LibCat.values) c.name: []};
  final stack = List<String>.from(roots);
  while (stack.isNotEmpty) {
    final dirPath = stack.removeLast();
    List<FileSystemEntity> items;
    try {
      items = Directory(dirPath).listSync(followLinks: false);
    } catch (_) {
      continue;
    }
    for (final e in items) {
      final name = p.basename(e.path);
      if (name.startsWith('.')) continue;
      if (e is Directory) {
        if (name == 'Android' && roots.contains(dirPath)) continue;
        stack.add(e.path);
      } else if (e is File) {
        final int size, mod;
        try {
          final st = e.statSync();
          size = st.size;
          mod = st.modified.millisecondsSinceEpoch;
        } catch (_) {
          continue;
        }
        final cat = _extMap[p.extension(name).toLowerCase().replaceFirst('.', '')];
        if (cat != null && !(cat == LibCat.photos && size < 5 * 1024)) {
          out[cat.name]!.add([e.path, size, mod]);
        }
        if (size > _bigBytes) out[LibCat.big.name]!.add([e.path, size, mod]);
      }
    }
  }
  for (final l in out.values) {
    l.sort((a, b) => (b[2] as int).compareTo(a[2] as int));
  }
  return out;
}

class DeviceLibrary extends ChangeNotifier {
  static const _ch = MethodChannel('zapshare/device');

  bool checked = false, access = false, loading = false, loaded = false, nativeMissing = false;
  List<StorageRoot> roots = [];
  Map<LibCat, List<LibItem>> items = {for (final c in LibCat.values) c: <LibItem>[]};
  List<AppEntry>? apps;
  bool loadingApps = false;
  int _emptyRetries = 0;

  List<LibItem> of(LibCat c) => items[c]!;

  Future<bool> hasAccess() async {
    if (!Platform.isAndroid) return true;
    try {
      nativeMissing = false;
      return await _ch.invokeMethod<bool>('hasAllFilesAccess') ?? false;
    } on MissingPluginException {
      nativeMissing = true;
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> requestAccess() async {
    try {
      await _ch.invokeMethod('requestAllFilesAccess');
    } catch (_) {}
  }

  /// Call on screen open and whenever the app returns to the foreground.
  Future<void> init({bool force = false}) async {
    final ok = await hasAccess();
    final justGranted = ok && !access && checked;
    if (ok != access || nativeMissing || !checked) {
      access = ok;
      checked = true;
      notifyListeners();
    }
    if (!ok) return;
    if (justGranted) {
      // Android needs a moment before storage becomes readable after the permission is granted.
      _emptyRetries = 0;
      loaded = false;
    }
    if ((!loaded && !loading) || force) await loadFiles();
    if (Platform.isAndroid && (apps == null || force) && !loadingApps) await loadApps();
  }

  Future<List<StorageRoot>> _findRoots() async {
    final found = <StorageRoot>[];
    final internal = Directory('/storage/emulated/0');
    if (internal.existsSync()) found.add(await _root('Phone Storage', internal.path));
    final seen = <String>{internal.path};
    // Android hides /storage from apps; the app-specific dirs of each volume reveal the volume roots.
    try {
      for (final d in await getExternalStorageDirectories() ?? <Directory>[]) {
        final i = d.path.indexOf('/Android/');
        if (i <= 0) continue;
        final root = d.path.substring(0, i);
        if (root.startsWith('/storage/emulated') || !seen.add(root)) continue;
        found.add(await _root('SD Card', root));
      }
    } catch (_) {}
    try {
      for (final e in Directory('/storage').listSync(followLinks: false)) {
        final n = p.basename(e.path);
        if (e is Directory && n != 'emulated' && n != 'self' && seen.add(e.path)) found.add(await _root('SD Card', e.path));
      }
    } catch (_) {}
    return found;
  }

  Future<StorageRoot> _root(String label, String path) async {
    try {
      final r = await Process.run('df', ['-k', path]);
      final lines = r.stdout.toString().trim().split('\n');
      final t = lines.last.trim().split(RegExp(r'\s+'));
      final total = int.parse(t[1]) * 1024, avail = int.parse(t[3]) * 1024;
      return StorageRoot(label, path, total, total - avail);
    } catch (_) {
      return StorageRoot(label, path, 0, 0);
    }
  }

  Future<void> loadFiles() async {
    loading = true;
    notifyListeners();
    try {
      roots = await _findRoots();
      final data = await compute(_scanRoots, roots.map((r) => r.path).toList());
      items = {
        for (final c in LibCat.values)
          c: [for (final r in data[c.name]!) LibItem(r[0] as String, r[1] as int, r[2] as int)],
      };
      loaded = true;
    } catch (_) {}
    // A scan that finds nothing right after access was granted is usually too early: try again shortly.
    final empty = items.values.every((l) => l.isEmpty);
    if (empty && _emptyRetries < 6) {
      _emptyRetries++;
      loaded = false;
      Future.delayed(const Duration(milliseconds: 800), () {
        if (!loading) init();
      });
    } else {
      loaded = true;
    }
    loading = false;
    notifyListeners();
  }

  Future<void> loadApps() async {
    loadingApps = true;
    notifyListeners();
    try {
      final raw = await _ch.invokeListMethod<Map>('listApps') ?? [];
      apps = [
        for (final m in raw)
          AppEntry(m['name'] as String, m['package'] as String, m['apk'] as String, (m['size'] as num).toInt(), m['icon'] as Uint8List?),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    } catch (_) {
      apps = [];
    }
    loadingApps = false;
    notifyListeners();
  }
}
