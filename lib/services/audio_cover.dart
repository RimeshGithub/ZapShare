import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';

/// Reads the embedded cover art straight out of an audio file (MP3 / ID3v2, M4A / MP4, FLAC) and returns a small
/// PNG. Used when the platform thumbnail provider gives nothing (typical for freshly received files on Windows).
class AudioCover {
  static const _maxBytes = 32 * 1024 * 1024;

  static Future<Uint8List?> thumb(String path, int size) async {
    try {
      final raw = await _extract(path);
      if (raw == null || raw.isEmpty) {
        debugPrint('AudioCover: no embedded cover found in $path');
        return null;
      }
      final codec = await ui.instantiateImageCodec(raw, targetWidth: size);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      frame.image.dispose();
      codec.dispose();
      return data?.buffer.asUint8List();
    } catch (e) {
      debugPrint('AudioCover: failed for $path: $e');
      return null;
    }
  }

  static Future<Uint8List?> _extract(String path) async {
    final f = await File(path).open();
    try {
      final head = await f.read(10);
      if (head.length < 10) return null;
      // IMPORTANT: every parser is awaited *inside* the try. A bare `return _id3(...)` would run the `finally` (and
      // close the file) while the parser is still reading: close() then throws "async operation pending", the file
      // handle is never released, and on Windows the file can no longer be deleted.
      if (head[0] == 0x49 && head[1] == 0x44 && head[2] == 0x33) return await _id3(f, head); // "ID3"
      if (head[0] == 0x66 && head[1] == 0x4C && head[2] == 0x61 && head[3] == 0x43) return await _flac(f); // "fLaC"
      if (head[4] == 0x66 && head[5] == 0x74 && head[6] == 0x79 && head[7] == 0x70) return await _mp4(f); // "ftyp"
      return null;
    } finally {
      try {
        await f.close();
      } catch (e) {
        debugPrint('AudioCover: close failed for $path: $e');
      }
    }
  }

  // ------------------------------------------------------------------ MP3 (ID3v2.2 / 2.3 / 2.4)

  static int _syncsafe(List<int> b, int o) =>
      ((b[o] & 0x7f) << 21) | ((b[o + 1] & 0x7f) << 14) | ((b[o + 2] & 0x7f) << 7) | (b[o + 3] & 0x7f);

  static Future<Uint8List?> _id3(RandomAccessFile f, Uint8List head) async {
    final ver = head[3];
    final flags = head[5];
    final size = _syncsafe(head, 6);
    if (size <= 0 || size > _maxBytes) return null;
    await f.setPosition(10);
    var tag = await f.read(size);
    if (ver <= 3 && (flags & 0x80) != 0) tag = _unsync(tag); // whole tag is unsynchronised (v2.2 / v2.3)
    var pos = 0;
    if (ver >= 3 && (flags & 0x40) != 0 && tag.length >= 4) {
      pos = ver == 4 ? _syncsafe(tag, 0) : ((tag[0] << 24) | (tag[1] << 16) | (tag[2] << 8) | tag[3]) + 4;
    }
    final idLen = ver == 2 ? 3 : 4;
    final hdr = ver == 2 ? 6 : 10;
    while (pos + hdr <= tag.length) {
      if (tag[pos] == 0) break; // padding
      final id = String.fromCharCodes(tag, pos, pos + idLen);
      final int fsz;
      if (ver == 2) {
        fsz = (tag[pos + 3] << 16) | (tag[pos + 4] << 8) | tag[pos + 5];
      } else if (ver == 4) {
        fsz = _syncsafe(tag, pos + 4);
      } else {
        fsz = (tag[pos + 4] << 24) | (tag[pos + 5] << 16) | (tag[pos + 6] << 8) | tag[pos + 7];
      }
      final start = pos + hdr;
      final end = start + fsz;
      if (fsz <= 0 || end > tag.length) break;
      if (id == 'APIC' || id == 'PIC') {
        var data = tag;
        var s = start, e = end;
        if (ver == 4) {
          final ff = tag[pos + 9];
          if ((ff & 0x0c) == 0) { // skip compressed / encrypted frames
            if ((ff & 0x01) != 0) s += 4; // data length indicator
            if ((ff & 0x02) != 0 || (flags & 0x80) != 0) { // frame (or whole v2.4 tag) is unsynchronised
              data = _unsync(Uint8List.sublistView(tag, s, e));
              s = 0;
              e = data.length;
            }
            final r = _apic(data, s, e, false);
            if (r != null) return r;
          }
        } else {
          if (ver == 3 && (tag[pos + 9] & 0xc0) == 0) { // skip compressed / encrypted frames
            if ((tag[pos + 9] & 0x20) != 0) s += 1; // grouping byte
            final r = _apic(data, s, e, false);
            if (r != null) return r;
          } else if (ver == 2) {
            final r = _apic(data, s, e, true);
            if (r != null) return r;
          }
        }
      }
      pos = end;
    }
    return null;
  }

  /// Removes ID3 unsynchronisation (the 0x00 inserted after every 0xFF).
  static Uint8List _unsync(Uint8List b) {
    final out = BytesBuilder(copy: false);
    var from = 0;
    for (var i = 0; i + 1 < b.length; i++) {
      if (b[i] == 0xFF && b[i + 1] == 0x00) {
        out.add(Uint8List.sublistView(b, from, i + 1));
        from = i + 2;
        i++;
      }
    }
    out.add(Uint8List.sublistView(b, from));
    return out.takeBytes();
  }

  static Uint8List? _apic(Uint8List t, int s, int e, bool v2) {
    var p = s;
    final enc = t[p++];
    if (v2) {
      p += 3; // 3-letter image format
    } else {
      while (p < e && t[p] != 0) p++; // mime type
      p++;
    }
    p++; // picture type
    if (enc == 1 || enc == 2) {
      while (p + 1 < e && !(t[p] == 0 && t[p + 1] == 0)) p += 2; // UTF-16 description
      p += 2;
    } else {
      while (p < e && t[p] != 0) p++;
      p++;
    }
    if (p >= e) return null;
    return Uint8List.sublistView(t, p, e);
  }

  // ------------------------------------------------------------------ FLAC

  static Future<Uint8List?> _flac(RandomAccessFile f) async {
    await f.setPosition(4);
    for (var i = 0; i < 64; i++) {
      final h = await f.read(4);
      if (h.length < 4) return null;
      final last = (h[0] & 0x80) != 0;
      final type = h[0] & 0x7f;
      final len = (h[1] << 16) | (h[2] << 8) | h[3];
      if (type == 6) {
        if (len > _maxBytes) return null;
        final b = await f.read(len);
        final bd = ByteData.sublistView(b);
        var p = 4; // picture type
        final mimeLen = bd.getUint32(p);
        p += 4 + mimeLen;
        final descLen = bd.getUint32(p);
        p += 4 + descLen;
        p += 16; // width, height, depth, colours
        final n = bd.getUint32(p);
        p += 4;
        if (p + n > b.length) return null;
        return Uint8List.sublistView(b, p, p + n);
      }
      await f.setPosition((await f.position()) + len);
      if (last) return null;
    }
    return null;
  }

  // ------------------------------------------------------------------ M4A / MP4

  /// Payload range [start, end) of the first box called [name] between [start] and [end].
  static Future<List<int>?> _box(RandomAccessFile f, int start, int end, String name) async {
    var pos = start;
    while (pos + 8 <= end) {
      await f.setPosition(pos);
      final h = await f.read(16);
      if (h.length < 8) return null;
      final bd = ByteData.sublistView(h);
      var size = bd.getUint32(0);
      final type = String.fromCharCodes(h, 4, 8);
      var hdr = 8;
      if (size == 1) {
        if (h.length < 16) return null;
        size = bd.getUint64(8);
        hdr = 16;
      } else if (size == 0) {
        size = end - pos;
      }
      if (size < hdr) return null;
      if (type == name) return [pos + hdr, pos + size];
      pos += size;
    }
    return null;
  }

  static Future<Uint8List?> _mp4(RandomAccessFile f) async {
    var cur = [0, await f.length()];
    for (final n in const ['moov', 'udta', 'meta', 'ilst', 'covr', 'data']) {
      final r = await _box(f, cur[0], cur[1], n);
      if (r == null) return null;
      cur = n == 'meta' ? [r[0] + 4, r[1]] : r; // "meta" is a full box: skip version/flags
    }
    final n = cur[1] - cur[0] - 8; // 8 bytes: data type + locale
    if (n <= 0 || n > _maxBytes) return null;
    await f.setPosition(cur[0] + 8);
    return await f.read(n);
  }
}