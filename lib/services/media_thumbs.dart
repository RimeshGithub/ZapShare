import 'dart:collection';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'audio_cover.dart';

/// Video frame / album-art thumbnails, extracted natively (Android: MediaMetadataRetriever, Windows: shell thumbnails).
/// Returns null when there is none, so callers fall back to the category icon.
class MediaThumbs {
  static const _android = MethodChannel('zapshare/device'); // MainActivity.kt `mediaThumb`
  static const _windows = MethodChannel('zapshare/thumb'); // windows/runner/media_thumb_channel.cpp
  static const _cap = 400;
  static final _cache = LinkedHashMap<String, Future<Uint8List?>>();

  static bool get supported => Platform.isAndroid || Platform.isWindows;

  /// [video] true = video frame, false = embedded album art of an audio file; [appIcon] true = the program's own
  /// icon (.apk launcher icon on Android, .exe icon on Windows).
  static Future<Uint8List?> get(String path, {required bool video, bool appIcon = false, int size = 160}) {
    if (!supported || path.isEmpty) return Future.value(null);
    final key = '${appIcon ? 'k' : video ? 'v' : 'a'}|$size|$path';
    final hit = _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit; // refresh LRU position
      return hit;
    }
    final f = _load(path, video, appIcon, size);
    _cache[key] = f;
    // Don't remember misses: a file that was still being written (or locked) a moment ago may work now.
    f.then((v) {
      if (v == null && identical(_cache[key], f)) _cache.remove(key);
    });
    if (_cache.length > _cap) _cache.remove(_cache.keys.first);
    return f;
  }

  static Future<Uint8List?> _load(String path, bool video, bool appIcon, int size) async {
    try {
      // Windows music: read the cover art ourselves first. It is quick, holds the file only for a moment, and keeps
      // the Windows shell thumbnail machinery (which can keep a file locked) away from MP3 / M4A / FLAC files.
      if (Platform.isWindows && !video && !appIcon) {
        final c = await AudioCover.thumb(path, size);
        if (c != null) return c;
        final ext = path.toLowerCase().split('.').last;
        if (const ['mp3', 'm4a', 'flac'].contains(ext)) return null; // these were parsed: no embedded cover
      }
      final r = Platform.isWindows
          ? await _windows.invokeMethod<Uint8List>('get', {'path': path, 'size': size, 'icon': appIcon})
          : await _android.invokeMethod<Uint8List>('mediaThumb', {'path': path, 'video': video, 'apk': appIcon, 'size': size});
      if (r != null && r.isNotEmpty) return r;
      // Music with no shell/native thumbnail: read the cover art out of the file ourselves.
      if (!video && !appIcon && !Platform.isWindows) return AudioCover.thumb(path, size);
      return null;
    } catch (e) {
      debugPrint('MediaThumbs: $e'); // MissingPluginException => native patch (MainActivity.kt / media_thumb_channel.cpp) not applied or app not fully rebuilt
      return null;
    }
  }
}
