import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../models/models.dart';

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

  Future<void> start({required String id, required String Function() name, String Function()? user, required DeviceKind kind, required int tcpPort}) async {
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

  /// Handles one beacon, received by UDP broadcast OR by the TCP "hello" fallback below.
  void ingest(Map<String, dynamic> m, String ip) {
    if (m['app'] != 'zapshare' || m['id'] == _id) return;
    final old = peers[m['id']];
    final existed = old != null;
    peers[m['id']] = Peer(
      id: m['id'],
      name: ('${m['user'] ?? ''}').isNotEmpty ? m['user'] : m['name'],
      device: m['name'],
      ip: ip,
      kind: m['kind'] == 'desktop' ? DeviceKind.desktop : DeviceKind.phone,
      port: m['port'],
      receiving: m['rx'] != false, // older builds send no 'rx' flag: treat them as visible
    );
    if (!existed || old?.ip != ip || old?.receiving != (m['rx'] != false)) onChange?.call();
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

  Future<void> announce() async {
    final s = _sock;
    if (s == null) return;
    _name = _nameFn();
    final data = utf8.encode(jsonEncode({
      'app': 'zapshare', 'id': _id, 'name': _name, 'user': _userFn?.call() ?? '',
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
