import 'dart:collection';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Video frame / album-art thumbnails, extracted natively (Android: MediaMetadataRetriever, Windows: shell thumbnails).
/// Returns null when there is none, so callers fall back to the category icon.
class MediaThumbs {
  static const _android = MethodChannel('zapshare/device'); // MainActivity.kt `mediaThumb`
  static const _windows = MethodChannel('zapshare/thumb'); // windows/runner/media_thumb_channel.cpp
  static const _cap = 400;
  static final _cache = LinkedHashMap<String, Future<Uint8List?>>();

  static bool get supported => Platform.isAndroid || Platform.isWindows;

  /// [video] true = video frame, false = embedded album art of an audio file.
  static Future<Uint8List?> get(String path, {required bool video, int size = 160}) {
    if (!supported || path.isEmpty) return Future.value(null);
    final key = '${video ? 'v' : 'a'}|$size|$path';
    final hit = _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit; // refresh LRU position
      return hit;
    }
    final f = _load(path, video, size);
    _cache[key] = f;
    if (_cache.length > _cap) _cache.remove(_cache.keys.first);
    return f;
  }

  static Future<Uint8List?> _load(String path, bool video, int size) async {
    try {
      final r = Platform.isWindows
          ? await _windows.invokeMethod<Uint8List>('get', {'path': path, 'size': size})
          : await _android.invokeMethod<Uint8List>('mediaThumb', {'path': path, 'video': video, 'size': size});
      return (r == null || r.isEmpty) ? null : r;
    } catch (e) {
      debugPrint('MediaThumbs: $e'); // MissingPluginException => native patch (MainActivity.kt / media_thumb_channel.cpp) not applied or app not fully rebuilt
      return null;
    }
  }
}
