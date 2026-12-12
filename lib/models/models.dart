import 'dart:async';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

enum DeviceKind { phone, desktop }

class Peer {
  final String id, name, ip;
  final DeviceKind kind;
  final int port;
  final String? device; // raw device name (name = display name when known)
  DateTime lastSeen = DateTime.now();
  /// True only while that device is on its Receive screen (or otherwise ready to accept files).
  final bool receiving;
  /// Hash of the peer's profile picture as announced in its beacon ('' / null = no picture).
  final String? avatarHash;
  /// Local file with that peer's picture once downloaded (null = not available yet -> show the device icon).
  final String? avatarPath;
  Peer({required this.id, required this.name, required this.ip, required this.kind, required this.port, this.device, this.receiving = true, this.avatarHash, this.avatarPath});
}

enum FileCategory { image, video, audio, document, apk, archive, other }

extension FileCategoryX on FileCategory {
  String get label => const {
        FileCategory.image: 'Photos',
        FileCategory.video: 'Videos',
        FileCategory.audio: 'Music',
        FileCategory.document: 'Documents',
        FileCategory.apk: 'Apps',
        FileCategory.archive: 'Archives',
        FileCategory.other: 'Other',
      }[this]!;
  IconData get icon => const {
        FileCategory.image: Icons.image_rounded,
        FileCategory.video: Icons.movie_rounded,
        FileCategory.audio: Icons.music_note_rounded,
        FileCategory.document: Icons.description_rounded,
        FileCategory.apk: Icons.android_rounded,
        FileCategory.archive: Icons.folder_zip_rounded,
        FileCategory.other: Icons.insert_drive_file_rounded,
      }[this]!;
  Color get color => const Color(0xFF2563EB); // one shared color for every category icon
}

FileCategory categorize(String name) {
  final e = p.extension(name).toLowerCase().replaceFirst('.', '');
  const m = {
    FileCategory.image: ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic'],
    FileCategory.video: ['mp4', 'mkv', 'mov', 'avi', 'webm', '3gp', 'flv'],
    FileCategory.audio: ['mp3', 'wav', 'aac', 'flac', 'm4a', 'ogg', 'opus'],
    FileCategory.document: ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt', 'csv', 'rtf', 'md'],
    FileCategory.apk: ['apk', 'xapk', 'apks'],
    FileCategory.archive: ['zip', 'rar', '7z', 'tar', 'gz', 'bz2'],
  };
  for (final en in m.entries) {
    if (en.value.contains(e)) return en.key;
  }
  return FileCategory.other;
}

class PickedFile {
  final String path, name;
  final int size;
  final FileCategory category;
  PickedFile(this.path, this.name, this.size) : category = categorize(name);
}

class OfferFile {
  final String id, name;
  final int size;
  OfferFile(this.id, this.name, this.size);
}

class IncomingOffer {
  final String senderId, senderName;
  final List<OfferFile> files;
  IncomingOffer(this.senderId, this.senderName, this.files);
  int get total => files.fold(0, (a, f) => a + f.size);
}

enum TStatus { waiting, active, paused, done, failed, cancelled }

class CancelledException implements Exception {}

/// One file being sent or received. Notifies listeners (throttled) as bytes move.
class TransferItem extends ChangeNotifier {
  final String id, session, name;
  final int size;
  final bool outgoing;
  final Peer? peer;
  String peerName, path;
  TStatus status = TStatus.waiting;
  int transferred = 0;
  double speed = 0;
  String? error;
  bool verified = false, recorded = false, cancelled = false, reconnecting = false;
  void Function()? abort;
  String? remoteIp; // receiver side: address of the sender (used to tell it about a cancel)
  final DateTime started = DateTime.now();

  bool _paused = false;
  Completer<void>? _gate;
  final Stopwatch _sw = Stopwatch();
  int _lastMs = 0, _lastBytes = 0;

  TransferItem({
    required this.id,
    required this.session,
    required this.name,
    required this.size,
    required this.outgoing,
    required this.peerName,
    this.path = '',
    this.peer,
  });

  bool get running => status == TStatus.active || status == TStatus.paused || status == TStatus.waiting;
  double get progress => size == 0 ? (status == TStatus.done ? 1 : 0) : (transferred / size).clamp(0.0, 1.0);
  Duration? get eta => (speed > 1 && status == TStatus.active)
      ? Duration(seconds: ((size - transferred) / speed).ceil())
      : null;

  void begin({int from = 0}) {
    status = TStatus.active;
    reconnecting = false;
    transferred = from;
    speed = 0;
    error = null;
    cancelled = false;
    _paused = false;
    _sw
      ..reset()
      ..start();
    _lastMs = 0;
    _lastBytes = from;
    notifyListeners();
  }

  /// Connection dropped; the sender is trying to reconnect and resume.
  void markReconnecting() {
    reconnecting = true;
    status = TStatus.waiting;
    speed = 0;
    notifyListeners();
  }

  void tick(int n) {
    transferred += n;
    final ms = _sw.elapsedMilliseconds;
    if (ms - _lastMs >= 300) {
      final inst = (transferred - _lastBytes) * 1000 / (ms - _lastMs);
      speed = speed == 0 ? inst : speed * 0.6 + inst * 0.4;
      _lastMs = ms;
      _lastBytes = transferred;
      notifyListeners();
    }
  }

  /// Awaited between chunks: blocks while paused, throws when cancelled.
  Future<void> gate() async {
    if (cancelled) throw CancelledException();
    while (_paused) {
      _gate ??= Completer<void>();
      await _gate!.future;
      if (cancelled) throw CancelledException();
    }
  }

  void pause() {
    if (status != TStatus.active) return;
    _paused = true;
    status = TStatus.paused;
    speed = 0;
    notifyListeners();
  }

  void resume() {
    if (status != TStatus.paused) return;
    _paused = false;
    status = TStatus.active;
    _gate?.complete();
    _gate = null;
    notifyListeners();
  }

  void cancel() {
    if (!running) return;
    cancelled = true;
    _paused = false;
    status = TStatus.cancelled;
    _gate?.complete();
    _gate = null;
    abort?.call();
    notifyListeners();
  }

  void finishOk() {
    status = TStatus.done;
    verified = true;
    transferred = size;
    speed = 0;
    notifyListeners();
  }

  void fail(String e) {
    reconnecting = false;
    status = TStatus.failed;
    error = e;
    speed = 0;
    notifyListeners();
  }

  void resetForRetry() {
    status = TStatus.waiting;
    error = null;
    cancelled = false;
    recorded = false;
    transferred = 0;
    notifyListeners();
  }
}

class HistoryEntry {
  final String name, peer, status, path;
  final int size;
  final bool outgoing;
  final DateTime time;
  HistoryEntry(this.name, this.peer, this.status, this.path, this.size, this.outgoing, this.time);

  Map<String, dynamic> toJson() => {
        'n': name, 'p': peer, 's': status, 'path': path, 'sz': size, 'o': outgoing, 't': time.millisecondsSinceEpoch,
      };
  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
        j['n'], j['p'], j['s'], j['path'], j['sz'], j['o'], DateTime.fromMillisecondsSinceEpoch(j['t']));
}
