import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as pth;
import 'package:path_provider/path_provider.dart';
import '../models/models.dart';
import 'socket_reader.dart';

/// UDP broadcast discovery on the local network (Wi-Fi, hotspot, Wi-Fi Direct group).
class DiscoveryService {
  static const port = 45454;
  final Map<String, Peer> peers = {};
  /// Devices that are actually ready to receive. Only these are listed under "Nearby devices".
  List<Peer> get receivers => peers.values.where((p) => p.receiving).toList();
  /// Set by AppState: is THIS device currently ready to receive? Sent in every beacon.
  bool Function()? receivingNow;
  VoidCallback? onChange;
  RawDatagramSocket? _sock;
  Timer? _beacon, _prune;
  String _id = '', _name = '';
  DeviceKind _kind = DeviceKind.phone;
  int _tcpPort = 0;

  static bool _isPrivate(String ip) =>
      ip.startsWith('192.168.') || ip.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);

  static final _virtual = RegExp(r'rmnet|ccmni|tun\d|ppp|dummy|docker|veth|vethernet|virtualbox|vmware|vbox|wsl|hyper-v|bluetooth|^lo$', caseSensitive: false);
  static final _preferred = RegExp(r'wlan|wi-?fi|wireless|swlan|p2p|^ap\d|local area connection|^eth|en\d', caseSensitive: false);

  // Windows keeps stale IPv4 addresses on disabled / disconnected adapters (Wi-Fi radio off, hotspot off), and
  // NetworkInterface.list still reports them. Ask Windows which interfaces are really "Connected".
  static Set<String>? _winUp;
  static DateTime _winUpAt = DateTime.fromMillisecondsSinceEpoch(0);

  static Future<Set<String>?> _windowsConnected() async {
    if (!Platform.isWindows) return null;
    if (DateTime.now().difference(_winUpAt) < const Duration(seconds: 2)) return _winUp;
    Set<String>? up;
    try {
      final r = await Process.run('netsh', ['interface', 'show', 'interface']).timeout(const Duration(seconds: 3));
      final names = <String>{};
      var parsed = 0;
      for (final line in r.stdout.toString().split('\n')) {
        final m = RegExp(r'^\s*(\S+)\s+(\S+)\s+(\S+)\s+(.+?)\s*$').firstMatch(line);
        if (m == null || line.contains('---')) continue;
        parsed++;
        if (m.group(2)!.toLowerCase() == 'connected') names.add(m.group(4)!);
      }
      // Unparseable output (non-English Windows etc.): don't filter anything rather than hide a real network.
      if (parsed > 1) up = names;
    } catch (_) {}
    _winUp = up;
    _winUpAt = DateTime.now();
    return up;
  }

  /// All private IPv4 addresses of real (non-virtual, non-cellular) interfaces, Wi-Fi/hotspot first.
  static Future<List<String>> localIps({bool lanOnly = false}) async {
    final pref = <String>[], rest = <String>[];
    try {
      final up = await _windowsConnected();
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        if (_virtual.hasMatch(i.name)) continue;
        if (up != null && !up.contains(i.name)) continue; // disconnected adapter with a stale address
        for (final a in i.addresses) {
          if (a.isLoopback || !_isPrivate(a.address)) continue;
          (_preferred.hasMatch(i.name) ? pref : rest).add(a.address);
        }
      }
    } catch (_) {}
    // lanOnly: only real Wi-Fi / Ethernet / hotspot interfaces count as "a network" (not odd or cellular ones).
    return lanOnly ? pref : [...pref, ...rest];
  }

  /// The address to advertise, or null when there is no real network (never a link-local / virtual leftover).
  static Future<String?> localIp() async {
    final l = await localIps();
    return l.isEmpty ? null : l.first;
  }

  Future<void> start({required String id, required String Function() name, String Function()? user, String Function()? avatarHash, required DeviceKind kind, required int tcpPort}) async {
    _avHashFn = avatarHash;
    _id = id;
    _userFn = user;
    _kind = kind;
    _tcpPort = tcpPort;
    _nameFn = name;
    _name = name();
    await _bind();
    _beacon = Timer.periodic(const Duration(seconds: 2), (_) => announce());
    _prune = Timer.periodic(const Duration(seconds: 3), (_) {
      final n = peers.length;
      peers.removeWhere((_, p) => DateTime.now().difference(p.lastSeen).inSeconds > 11);
      if (peers.length != n) onChange?.call();
    });
    announce();
  }

  Future<void> _bind() async {
    _sock?.close();
    final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, port, reuseAddress: true);
    s.broadcastEnabled = true;
    _sock = s;
    s.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = s.receive();
      if (d == null) return;
      try {
        ingest(jsonDecode(utf8.decode(d.data)) as Map<String, dynamic>, d.address.address);
      } catch (_) {}
    });
  }

  // ------------------------------------------------------------- peer profile pictures
  // The beacon only carries a short hash ('av') of the sender's picture. When a hash is new to us we download the
  // (small, 256x256) picture once over the TCP port, verify the hash and cache it. Nothing is re-downloaded while
  // the hash stays the same.
  static const _maxAvatarBytes = 512 * 1024;
  final Map<String, String> _avFile = {}; // peer id -> cached file
  final Map<String, String> _avHave = {}; // peer id -> hash of that cached file
  final Map<String, DateTime> _avFailAt = {}; // peer id -> last failed attempt
  final Set<String> _avBusy = {};

  String? _cachedAvatar(String id, String? hash) =>
      (hash != null && hash.isNotEmpty && _avHave[id] == hash && _avFile[id] != null && File(_avFile[id]!).existsSync()) ? _avFile[id] : null;

  void _syncAvatar(String id, String ip, int port, String hash) {
    if (hash.isEmpty) {
      // The peer removed its picture: forget the cached one.
      final f = _avFile.remove(id);
      _avHave.remove(id);
      if (f != null) { try { File(f).deleteSync(); } catch (_) {} }
      return;
    }
    if (_avHave[id] == hash || port == 0 || _avBusy.contains(id)) return;
    final failed = _avFailAt[id];
    if (failed != null && DateTime.now().difference(failed) < const Duration(seconds: 20)) return;
    _avBusy.add(id);
    () async {
      Socket? t;
      try {
        t = await Socket.connect(ip, port, timeout: const Duration(seconds: 2));
        t.write('{"type":"avatar"}\n');
        await t.flush().timeout(const Duration(seconds: 2));
        final r = SocketReader(t);
        final h = jsonDecode(await r.readLine().timeout(const Duration(seconds: 5))) as Map<String, dynamic>;
        final size = (h['size'] as num?)?.toInt() ?? 0;
        if (h['type'] != 'avatar' || size <= 0 || size > _maxAvatarBytes) throw 'no avatar';
        final out = BytesBuilder(copy: false);
        while (out.length < size) {
          final c = await r.readChunk(size - out.length).timeout(const Duration(seconds: 10));
          if (c == null) throw 'closed';
          out.add(c);
        }
        final bytes = out.takeBytes();
        if (md5.convert(bytes).toString() != hash) throw 'hash mismatch';
        final dir = Directory(pth.join((await getApplicationSupportDirectory()).path, 'peer_avatars'));
        await dir.create(recursive: true);
        final safeId = id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
        final file = File(pth.join(dir.path, '${safeId}_$hash.png'));
        await file.writeAsBytes(bytes, flush: true);
        final old = _avFile[id];
        _avFile[id] = file.path;
        _avHave[id] = hash;
        _avFailAt.remove(id);
        if (old != null && old != file.path) { try { File(old).deleteSync(); } catch (_) {} }
        // Make the already-listed peer pick up its new picture.
        final cur = peers[id];
        if (cur != null) {
          peers[id] = Peer(id: cur.id, name: cur.name, device: cur.device, ip: cur.ip, kind: cur.kind, port: cur.port, receiving: cur.receiving, avatarHash: hash, avatarPath: file.path);
        }
        onChange?.call();
      } catch (_) {
        _avFailAt[id] = DateTime.now();
      } finally {
        t?.destroy();
        _avBusy.remove(id);
      }
    }();
  }

  /// Handles one beacon, received by UDP broadcast OR by the TCP "hello" fallback below.
  void ingest(Map<String, dynamic> m, String ip) {
    if (m['app'] != 'zapshare' || m['id'] == _id) return;
    final old = peers[m['id']];
    final existed = old != null;
    final av = '${m['av'] ?? ''}';
    final port = (m['port'] as num?)?.toInt() ?? 0;
    peers[m['id']] = Peer(
      id: m['id'],
      name: ('${m['user'] ?? ''}').isNotEmpty ? m['user'] : m['name'],
      device: m['name'],
      ip: ip,
      kind: m['kind'] == 'desktop' ? DeviceKind.desktop : DeviceKind.phone,
      port: m['port'],
      receiving: m['rx'] != false, // older builds send no 'rx' flag: treat them as visible
      avatarHash: av,
      avatarPath: _cachedAvatar(m['id'], av),
    );
    _syncAvatar(m['id'], ip, port, av);
    if (!existed || old?.ip != ip || old?.receiving != (m['rx'] != false) || old?.avatarHash != av || old?.avatarPath != peers[m['id']]?.avatarPath) onChange?.call();
  }

  final Set<String> _helloBusy = {};

  /// Fallback for devices that can SEND to us but whose broadcasts we cannot RECEIVE (typically a Windows firewall
  /// blocking inbound UDP on a "Public" network, e.g. a phone's hotspot). Every peer whose beacon we do hear gets our
  /// beacon over TCP too (the app's TCP port is already allowed because file transfer needs it).
  void _helloPeers(List<int> data) {
    for (final p in peers.values.toList()) {
      if (p.port == 0 || !_helloBusy.add(p.id)) continue;
      () async {
        Socket? t;
        try {
          t = await Socket.connect(p.ip, p.port, timeout: const Duration(seconds: 1));
          t.write('${utf8.decode(data).replaceFirst('{', '{"type":"hello",')}\n');
          await t.flush().timeout(const Duration(seconds: 1));
        } catch (_) {
        } finally {
          t?.destroy();
          _helloBusy.remove(p.id);
        }
      }();
    }
  }

  /// Re-creates the UDP socket after the active network changed (hotspot started / joined / left),
  /// so beacons go out on the new interface. Existing discovery logic is otherwise untouched.
  Future<void> rebind() async {
    if (_sock == null) return;
    peers.clear();
    onChange?.call();
    try {
      await _bind();
    } catch (_) {}
    announce();
  }

  late String Function() _nameFn;
  String Function()? _userFn;
  String Function()? _avHashFn;

  Future<void> announce() async {
    final s = _sock;
    if (s == null) return;
    _name = _nameFn();
    final data = utf8.encode(jsonEncode({
      'app': 'zapshare', 'id': _id, 'name': _name, 'user': _userFn?.call() ?? '', 'av': _avHashFn?.call() ?? '',
      'kind': _kind == DeviceKind.desktop ? 'desktop' : 'phone', 'port': _tcpPort,
      'rx': receivingNow?.call() ?? false,
    }));
    final targets = <String>{'255.255.255.255'};
    // Broadcast on every real private interface (Wi-Fi, hotspot, Windows Mobile Hotspot adapter).
    for (final ip in await localIps()) {
      targets.add('${ip.substring(0, ip.lastIndexOf('.'))}.255');
    }
    for (final t in targets) {
      try {
        s.send(data, InternetAddress(t), port);
      } catch (_) {}
    }
    _helloPeers(data);
  }

  void refresh() {
    peers.clear();
    onChange?.call();
    announce();
  }

  void stop() {
    _beacon?.cancel();
    _prune?.cancel();
    _sock?.close();
  }
}
