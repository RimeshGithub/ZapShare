import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import '../core/utils.dart';
import '../models/models.dart';
import 'socket_reader.dart';

/// TCP transfer engine.
///
/// Protocol (newline-delimited JSON headers + raw bytes):
///  1. Control connection: sender -> {"type":"offer",...}; receiver answers {"type":"accept"|"reject"}
///     (incoming transfers are accepted automatically).
///  2. One data connection PER FILE (up to 3 in parallel): sender -> {"type":"file","resume":bool,...};
///     receiver -> {"type":"start","offset":N} (N>0 when a partial .part file can be continued);
///     sender then streams bytes N..end; once all bytes are on disk the receiver answers {"type":"ok"}. Files are streamed in chunks, never loaded into RAM.
///     If the connection drops, the sender reconnects (up to 3 times) and resumes from the partial file.
class TransferService {
  static const port = 45455;
  static const parallel = 3;

  Future<bool> Function(IncomingOffer)? onOffer;
  void Function(TransferItem)? onItem, onDone;
  void Function(Map<String, dynamic>, String ip)? onHello; // discovery beacon delivered over TCP
  /// Our (small, already resized) profile picture as PNG bytes, or null when we have none.
  Uint8List? Function()? avatarBytes;
  late String Function() downloadDir, selfName;
  String selfId = '';

  final Map<String, Map<String, TransferItem>> _sessions = {};
  final Map<String, Map<String, TransferItem>> _outgoing = {}; // sender side: session -> id -> item
  ServerSocket? _server;

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.anyIPv4, port, shared: true);
    _server!.listen(_handle, onError: (_) {});
    unawaited(_cleanupPartials());
  }

  /// Incomplete downloads older than 24 h are removed (younger ones may still be resumed).
  Future<void> _cleanupPartials() async {
    try {
      final root = Directory(downloadDir());
      if (!await root.exists()) return;
      await for (final e in root.list(recursive: true, followLinks: false)) {
        if (e is File && e.path.endsWith('.part')) {
          final age = DateTime.now().difference((await e.stat()).modified);
          if (age.inHours >= 24) await e.delete();
        }
      }
    } catch (_) {}
  }

  void stop() => _server?.close();

  // ---------------------------------------------------------------- receiving

  Future<void> _handle(Socket s) async {
    s.setOption(SocketOption.tcpNoDelay, true);
    final r = SocketReader(s);
    try {
      final h = jsonDecode(await r.readLine().timeout(const Duration(seconds: 10))) as Map<String, dynamic>;
      if (h['type'] == 'offer') {
        await _handleOffer(s, h);
      } else if (h['type'] == 'file') {
        await _receive(s, r, h);
      } else if (h['type'] == 'hello') {
        onHello?.call(h, s.remoteAddress.address);
      } else if (h['type'] == 'cancel') {
        _remoteCancel(h);
      } else if (h['type'] == 'avatar') {
        // A nearby device asks for our profile picture: reply with a header line, then the raw bytes.
        final b = avatarBytes?.call();
        if (b == null || b.isEmpty) {
          s.write('{"type":"avatar","size":0}\n');
        } else {
          s.write('${jsonEncode({'type': 'avatar', 'size': b.length})}\n');
          s.add(b);
        }
        await s.flush().timeout(const Duration(seconds: 10));
      }
    } catch (_) {
    } finally {
      s.destroy();
    }
  }

  /// The other device cancelled this file: mark it cancelled here too (instead of "Connection lost").
  void _remoteCancel(Map<String, dynamic> h) {
    final item = _sessions[h['session']]?['${h['id']}'] ?? _outgoing[h['session']]?['${h['id']}'];
    if (item == null || !item.running) return;
    item.cancel(); // also aborts the socket and stops reconnect attempts
    if (!item.outgoing && item.path.isNotEmpty) {
      try { File('${item.path}.part').deleteSync(); } catch (_) {}
    }
    onDone?.call(item);
  }

  /// Tell the other device we are cancelling, BEFORE the data socket is torn down, so it shows "Cancelled".
  Future<void> notifyCancel(TransferItem it) async {
    final ip = it.outgoing ? it.peer?.ip : it.remoteIp;
    final prt = it.outgoing ? it.peer?.port : port;
    if (ip == null || prt == null || it.status == TStatus.done || it.status == TStatus.failed || it.status == TStatus.cancelled) return;
    Socket? s;
    try {
      s = await Socket.connect(ip, prt, timeout: const Duration(seconds: 1));
      s.write('${jsonEncode({'type': 'cancel', 'session': it.session, 'id': it.id})}\n');
      await s.flush().timeout(const Duration(seconds: 1));
    } catch (_) {
    } finally {
      s?.destroy();
    }
  }

  String _safe(String n) {
    final b = p.basename(n.replaceAll('\\', '/')).replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_');
    return b.isEmpty ? 'file' : b;
  }

  Future<void> _handleOffer(Socket s, Map<String, dynamic> h) async {
    final sender = h['sender'] as Map;
    final files = (h['files'] as List).cast<Map>();
    final offer = IncomingOffer(sender['id'], sender['name'],
        [for (final f in files) OfferFile('${f['id']}', _safe(f['name']), f['size'] as int)]);
    final ok = await (onOffer?.call(offer) ?? Future.value(false));
    if (ok) {
      final map = <String, TransferItem>{};
      for (final f in offer.files) {
        final it = TransferItem(id: f.id, session: h['session'], name: f.name, size: f.size, outgoing: false, peerName: offer.senderName);
        map[f.id] = it;
        onItem?.call(it);
      }
      _sessions[h['session']] = map;
    }
    s.write('${jsonEncode({'type': ok ? 'accept' : 'reject'})}\n');
    await s.flush();
  }

  /// Never overwrite: "photo.jpg" -> "photo (1).jpg" -> "photo (2).jpg" ...
  Future<String> _uniquePath(String dir, String name) async {
    var path = p.join(dir, name);
    final base = p.basenameWithoutExtension(name), ext = p.extension(name);
    var i = 1;
    while (await File(path).exists() || await File('$path.part').exists()) {
      path = p.join(dir, '$base ($i)$ext');
      i++;
    }
    return path;
  }

  Future<void> _receive(Socket s, SocketReader r, Map<String, dynamic> h) async {
    final item = _sessions[h['session']]?['${h['id']}'];
    if (item == null || item.status == TStatus.done) return;
    if (item.status == TStatus.cancelled) {
      // Only an explicit Retry from the sender may revive a cancelled file; stray reconnects stay refused.
      if (h['retry'] != true) return;
      item.resetForRetry();
    }
    item.abort = s.destroy;
    item.remoteIp = s.remoteAddress.address;
    // Received files are sorted into Photos / Videos / Music / Documents / Apps / Archives / Other.
    final dir = p.join(downloadDir(), categorize(item.name).label);
    await Directory(dir).create(recursive: true);

    // Resume: continue an existing partial file for this same item when the sender asks for it.
    var offset = 0;
    if (h['resume'] == true && item.path.isNotEmpty) {
      final part = File('${item.path}.part');
      if (await part.exists()) {
        final len = await part.length();
        if (len <= item.size) offset = len;
      }
    }
    if (offset == 0) {
      if (item.path.isNotEmpty) {
        try { await File('${item.path}.part').delete(); } catch (_) {}
      }
      item.path = await _uniquePath(dir, item.name);
    }
    final tmp = File('${item.path}.part');
    s.write('${jsonEncode({'type': 'start', 'offset': offset})}\n');
    await s.flush();

    IOSink? sink;
    item.begin(from: offset);
    try {
      sink = tmp.openWrite(mode: offset > 0 ? FileMode.append : FileMode.write);
      var got = offset, n = 0;
      while (got < item.size) {
        await item.gate();
        final c = await r.readChunk(min(262144, item.size - got));
        if (c == null) {
          // Give a "cancel" message from the sender a moment to arrive before calling this a lost connection.
          await Future.delayed(const Duration(milliseconds: 600));
          if (item.status == TStatus.cancelled) throw CancelledException();
          throw 'Connection lost';
        }
        sink.add(c);
        got += c.length;
        item.tick(c.length);
        if (++n % 16 == 0) await sink.flush(); // keep disk back-pressure bounded
      }
      await sink.close();
      await tmp.rename(item.path);
      s.write('{"type":"ok"}\n');
      await s.flush();
      item.finishOk();
    } catch (e) {
      try { await sink?.close(); } catch (_) {}
      final cancelled = item.status == TStatus.cancelled || e is CancelledException;
      // Keep the .part file after a dropped connection so the sender can resume; remove it on cancel.
      if (cancelled) {
        try { if (await tmp.exists()) await tmp.delete(); } catch (_) {}
      }
      if (item.status != TStatus.cancelled) item.fail(e is CancelledException ? 'Cancelled' : '$e');
    }
    onDone?.call(item);
  }

  // ------------------------------------------------------------------ sending

  Future<List<TransferItem>> send(Peer peer, List<PickedFile> files) async {
    final session = newId();
    final items = [
      for (var i = 0; i < files.length; i++)
        TransferItem(id: '$i', session: session, name: files[i].name, size: files[i].size,
            outgoing: true, peerName: peer.name, path: files[i].path, peer: peer)
    ];
    final s = await Socket.connect(peer.ip, peer.port, timeout: const Duration(seconds: 5));
    try {
      s.write('${jsonEncode({
        'type': 'offer', 'session': session,
        'sender': {'id': selfId, 'name': selfName()},
        'files': [for (final it in items) {'id': it.id, 'name': it.name, 'size': it.size}],
      })}\n');
      await s.flush();
      final resp = jsonDecode(await SocketReader(s).readLine().timeout(const Duration(seconds: 90))) as Map;
      if (resp['type'] != 'accept') throw 'The other device declined the transfer';
    } finally {
      s.destroy();
    }
    _outgoing[session] = {for (final it in items) it.id: it};
    items.forEach((it) => onItem?.call(it));
    unawaited(_runQueue(items));
    return items;
  }

  Future<void> _runQueue(List<TransferItem> items) async {
    final q = Queue.of(items);
    await Future.wait(List.generate(min(parallel, items.length), (_) async {
      while (q.isNotEmpty) {
        final it = q.removeFirst();
        if (it.status == TStatus.waiting) await sendOne(it);
      }
    }));
  }

  void retry(TransferItem it) {
    if (!it.outgoing || it.peer == null) return;
    it.resetForRetry();
    unawaited(sendOne(it, resume: true, retry: true)); // receiver decides the offset (0 if nothing to resume)
  }

  static const maxReconnects = 3;

  Future<void> sendOne(TransferItem item, {bool resume = false, bool retry = false}) async {
    var attempt = 0;
    var useResume = resume;
    while (item.status != TStatus.cancelled) {
      Socket? s;
      try {
        s = await Socket.connect(item.peer!.ip, item.peer!.port, timeout: const Duration(seconds: 5));
        s.setOption(SocketOption.tcpNoDelay, true);
        final sock = s;
        item.abort = sock.destroy;
        final rd = SocketReader(s); // one reader per socket (a socket stream can be listened to once)
        s.write('${jsonEncode({'type': 'file', 'session': item.session, 'id': item.id, 'name': item.name, 'size': item.size, 'resume': useResume, if (retry && attempt == 0) 'retry': true})}\n');
        final start = jsonDecode(await rd.readLine().timeout(const Duration(seconds: 15))) as Map;
        if (start['type'] != 'start') throw 'Unexpected reply from the other device';
        final offset = ((start['offset'] as num?) ?? 0).toInt().clamp(0, item.size);
        item.begin(from: offset);
        var n = 0;
        await for (final c in File(item.path).openRead(offset)) {
          await item.gate();
          s.add(c);
          item.tick(c.length);
          if (++n % 16 == 0) await s.flush();
        }
        await s.flush();
        final resp = jsonDecode(await rd.readLine().timeout(const Duration(seconds: 60))) as Map;
        if (resp['type'] == 'ok') {
          item.finishOk();
        } else {
          item.fail('The receiver could not save the file');
        }
        break;
      } catch (e) {
        if (item.status == TStatus.cancelled || e is CancelledException) break;
        if (e is FileSystemException || ++attempt > maxReconnects) {
          item.fail(e is FileSystemException ? 'Could not read the file: ${e.message}' : 'Connection interrupted: $e');
          break;
        }
        // Network hiccup: wait, then reconnect and resume from the receiver's partial file.
        item.markReconnecting();
        useResume = true;
        await Future.delayed(Duration(seconds: 2 * attempt));
      } finally {
        s?.destroy();
      }
    }
    onDone?.call(item);
  }
}
