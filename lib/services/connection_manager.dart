import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../models/models.dart';
import 'direct_link.dart';
import 'discovery_service.dart';

enum ConnRole { none, send, receive }

enum ConnState { idle, needWifi, checkingNetwork, searching, creatingHotspot, waitingForDevice, connecting, connected, transferring, reconnecting, failed }

extension ConnStateX on ConnState {
  String get label => const {
        ConnState.idle: '',
        ConnState.needWifi: 'Turn on Wi‑Fi',
        ConnState.checkingNetwork: 'Checking network…',
        ConnState.searching: 'Searching for devices…',
        ConnState.creatingHotspot: 'Creating connection…',
        ConnState.waitingForDevice: 'Waiting for device…',
        ConnState.connecting: 'Connecting…',
        ConnState.connected: 'Connected',
        ConnState.transferring: 'Transferring',
        ConnState.reconnecting: 'Reconnecting…',
        ConnState.failed: 'Connection failed',
      }[this]!;

  bool get busy => const {ConnState.needWifi, ConnState.checkingNetwork, ConnState.searching, ConnState.creatingHotspot, ConnState.waitingForDevice, ConnState.connecting, ConnState.reconnecting}.contains(this);
}

/// Central place that decides HOW two devices get connected.
///
///  Priority 1: a shared local network (Wi-Fi / hotspot) -> existing UDP discovery + TCP transfer, untouched.
///  Priority 2: nobody found (or no network at all) -> temporary hotspot via [DirectLink]. The receiver is
///              preferred as the host (like SHAREit); the sender can host instead when the receiver cannot.
///
/// It also watches the network interfaces, restarts discovery whenever they change, checks that a peer is
/// really reachable before a transfer starts, and exposes one [state] for the UI.
class ConnectionManager {
  ConnectionManager({required this.direct, required this.discovery, required this.transfers, required this.notify});

  final DirectLink direct;
  final DiscoveryService discovery;
  final List<TransferItem> Function() transfers;
  final VoidCallback notify;

  ConnRole role = ConnRole.none;
  DateTime? _roleSince;
  String? probeError;
  bool hasNetwork = false, hasInternet = false;
  /// Address of the live LAN interface (same source as [hasNetwork]); null when Wi-Fi and hotspot are both off.
  String? lanIp;
  Set<String> _ips = {};
  Timer? _timer;

  static const searchGrace = Duration(seconds: 12);

  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _tick());
    _tick();
  }

  void dispose() => _timer?.cancel();

  // ------------------------------------------------------------ network watch

  Future<void> _tick() async {
    final ips = (await DiscoveryService.localIps(lanOnly: true)).toSet();
    final changed = !setEquals(ips, _ips);
    _ips = ips;
    hasNetwork = ips.isNotEmpty;
    final newIp = ips.isEmpty ? null : ips.first;
    final ipChanged = newIp != lanIp;
    lanIp = newIp;
    if (changed || ipChanged) {
      // Network changed (joined/left Wi-Fi, hotspot on/off): new socket on the new interface.
      await discovery.rebind();
      unawaited(_checkInternet());
      notify();
    } else if (role != ConnRole.none) {
      notify(); // lets time-based suggestions (fallback offer) appear
    }
  }

  /// Informational only: ZapShare never needs the internet.
  Future<void> _checkInternet() async {
    var ok = false;
    if (hasNetwork) {
      try {
        ok = (await InternetAddress.lookup('example.com').timeout(const Duration(seconds: 2))).isNotEmpty;
      } catch (_) {}
    }
    if (ok != hasInternet) {
      hasInternet = ok;
      notify();
    }
  }

  String get networkText => !hasNetwork
      ? 'Not connected to a Wi‑Fi or hotspot network'
      : '';

  // -------------------------------------------------------------------- flows

  /// Receiver pressed Receive: use the current network if there is one, else offer/create a hotspot.
  /// False until the network check (and, if needed, the hotspot decision) is finished: the Receive screen shows
  /// no QR code before that, so it never displays a code that is about to be replaced.
  bool receiveReady = false;

  Future<void> startReceiving() async {
    _releasePending = false;
    receiveReady = false;
    _begin(ConnRole.receive);
    try {
      await _startReceiving();
    } finally {
      if (role == ConnRole.receive) {
        receiveReady = true;
        notify();
      }
    }
  }

  Future<void> _startReceiving() async {
    await _tick();
    // Wi-Fi switched off? Ask for it, then use whatever network it joins before falling back to a hotspot.
    if (Platform.isAndroid && !hasNetwork && await direct.ensureWifiOn() && direct.wifiJustEnabled) {
      for (var i = 0; i < 10 && !hasNetwork && role == ConnRole.receive; i++) {
        await Future.delayed(const Duration(seconds: 1));
        await _tick();
      }
    }
    bool canHost() => role == ConnRole.receive && direct.supported && !direct.active && !direct.busy;
    // Not on any network at all -> there is nothing to wait for, create the hotspot right away.
    if (!hasNetwork && canHost()) {
      await direct.startHosting();
      return;
    }
    // Android AND Windows behave the same: already on a network, so still bring up Wi-Fi Direct automatically so the
    // Receive screen shows the Wi-Fi Direct box + QR. No hotspot fallback here (a hotspot can knock a single-radio
    // device off its Wi-Fi); if Wi-Fi Direct fails the normal LAN QR stays.
    if (canHost()) {
      await direct.startHosting(hotspotFallback: false);
      return;
    }
  }

  /// Sender opened the device list: search the current network, fall back to a hotspot if nothing shows up.
  Future<void> startSending() async {
    _releasePending = false;
    _begin(ConnRole.send);
    await _tick();
    // Wi-Fi switched off? Ask for it; discovery restarts by itself once a network appears.
    if (Platform.isAndroid && !hasNetwork) await direct.ensureWifiOn();
  }

  void _begin(ConnRole r) {
    role = r;
    _roleSince = DateTime.now();
    probeError = null;
    if (!direct.active) direct.clearError();
    discovery.announce(); // senders see this device (or stop seeing it) immediately
    notify();
  }

  bool _releasePending = false; // legacy flag: the temporary network is only closed by the Disconnect button

  /// Leaving Receive/Send keeps the temporary hotspot / Wi-Fi Direct link up (more files can follow);
  /// it is closed only by the Disconnect button or when the app exits.
  void endRole() {
    receiveReady = false;
    role = ConnRole.none;
    _roleSince = null;
    // Tell senders right away that this device is no longer receiving. A single UDP broadcast can be lost on Wi-Fi
    // (then the device would linger for a few seconds), so send it a few times.
    discovery.announce();
    for (final ms in [250, 700, 1400]) {
      Future.delayed(Duration(milliseconds: ms), discovery.announce);
    }
  }

  /// True when it makes sense to offer the temporary hotspot to the user.
  bool get fallbackSuggested =>
      role != ConnRole.none &&
      direct.supported &&
      !direct.active &&
      !direct.busy &&
      discovery.receivers.isEmpty &&
      (!hasNetwork || (_roleSince != null && DateTime.now().difference(_roleSince!) > searchGrace));

  // -------------------------------------------------------------- reachability

  /// null = reachable. Otherwise a message that says what is actually wrong.
  Future<String?> probe(Peer p) async {
    if (!hasNetwork) {
      probeError = 'This device is not on a local network. Join the same Wi‑Fi, or use a direct connection. (The internet is not needed.)';
      notify();
      return probeError;
    }
    for (var i = 0; i < 2; i++) {
      try {
        final s = await Socket.connect(p.ip, p.port, timeout: const Duration(seconds: 3));
        s.destroy();
        probeError = null;
        return null;
      } catch (_) {
        if (i == 0) await Future.delayed(const Duration(milliseconds: 500));
      }
    }
    probeError = 'Cannot reach ${p.name}. Keep ZapShare open on that device and make sure both are on the same network.';
    notify();
    return probeError;
  }

  // -------------------------------------------------------------------- state

  ConnState get state {
    final items = transfers();
    if (items.any((t) => t.reconnecting)) return ConnState.reconnecting;
    if (items.any((t) => t.status == TStatus.active || t.status == TStatus.paused)) return ConnState.transferring;
    if (direct.wifiPrompt) return ConnState.needWifi;
    if (direct.error != null && direct.state == LinkState.joined) return ConnState.failed;
    switch (direct.state) {
      case LinkState.working:
        return direct.isHost ? ConnState.creatingHotspot : ConnState.connecting;
      case LinkState.hosting:
        return ConnState.waitingForDevice;
      case LinkState.joined:
        return ConnState.connecting;
      case LinkState.connected:
        return ConnState.connected;
      case LinkState.idle:
        break;
    }
    if (direct.error != null || probeError != null) return ConnState.failed;
    if (role == ConnRole.none) return ConnState.idle;
    if (_roleSince != null && DateTime.now().difference(_roleSince!) < const Duration(milliseconds: 1500)) return ConnState.checkingNetwork;
    if (role == ConnRole.send ? discovery.receivers.isNotEmpty : discovery.peers.isNotEmpty) return ConnState.connected;
    return role == ConnRole.send ? ConnState.searching : ConnState.waitingForDevice;
  }

  /// Human-readable explanation for the current state (no IP addresses).
  String get detail {
    final st = state;
    switch (st) {
      case ConnState.failed:
        return direct.error ?? probeError ?? 'Something went wrong.';
      case ConnState.needWifi:
      case ConnState.creatingHotspot:
      case ConnState.waitingForDevice:
      case ConnState.connecting:
        return direct.status ?? (role == ConnRole.receive ? 'Ask the sender to open ZapShare and tap Send.' : '');
      case ConnState.connected:
        return direct.peerName != null ? 'Connected to ${direct.peerName}' : 'Ready to transfer.';
      case ConnState.reconnecting:
        return 'The connection dropped. Resuming where it stopped…';
      default:
        return '';
    }
  }
}
