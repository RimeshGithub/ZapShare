import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/models.dart';

/// idle -> working -> hosting/joined (OS confirmed the network) -> connected (the other device was actually seen).
enum LinkState { idle, working, hosting, joined, connected }

/// How the temporary network was brought up.
enum LinkMode { hotspot, wifiDirect }

/// Fallback when both devices are not on one Wi-Fi: one side creates a temporary hotspot, the other joins it.
/// Discovery (UDP) and transfers (TCP) are the existing services; this class only brings a shared network up/down.
///  - Android: LocalOnlyHotspot to host, WifiNetworkSpecifier to join (Android 10+, system shows an approval prompt).
///  - Windows: WinRT tethering manager (via PowerShell) to host, `netsh wlan` to join.
class DirectLink extends ChangeNotifier {
  static const _ch = MethodChannel('zapshare/device');
  static const _wd = MethodChannel('zapshare/wifidirect'); // Windows Wi-Fi Direct (C++/WinRT plugin)

  LinkState state = LinkState.idle;
  bool isHost = false;
  bool lostHost = false; // Android: the hosted network was stopped by the system (the Receive screen restarts it quietly)
  String? ssid, pass, status, error, fix, peerName;
  String? _prevSsid; // Windows: network to go back to
  Set<String> _ignore = {};

  Set<String> Function()? peerIds;
  Future<void> Function()? onNetwork;

  /// Who we are (id, name, tcp port) - embedded in the QR code the host shows.
  Map<String, String> Function()? identity;

  /// Sender side: called once the OS confirmed we joined the receiver's hotspot. [peer] is the receiver's
  /// address when known (hotspot gateway / address from the QR), otherwise null and discovery finds it.
  Future<void> Function(Peer? peer)? onJoined;

  String security = 'WPA2';
  LinkMode mode = LinkMode.hotspot;
  bool _p2pClient = false; // Android client joined through WifiP2pManager (not a WifiNetworkSpecifier)
  // ---- Wi-Fi switch handling (Android)
  bool wifiPrompt = false; // waiting for the person to switch Wi-Fi on
  bool wifiJustEnabled = false;
  bool _wifiCancel = false;
  DateTime? _wifiDeclinedAt;
  Future<bool>? _wifiFuture;

  /// Android: if Wi-Fi is switched off, open the Wi-Fi settings (Wi-Fi only, never mobile data), ask the person to turn it on and
  /// carry on automatically the moment it is on. Returns false if it stayed off (nothing is shown as a popup).
  /// Android: is the Wi-Fi switch on? (true on other platforms or if the Android helper can't tell)
  Future<bool> wifiIsOn() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _ch.invokeMethod<bool>('wifiEnabled') ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<bool> ensureWifiOn({bool force = false, Duration wait = const Duration(seconds: 90)}) {
    if (!Platform.isAndroid) return Future.value(true);
    return _wifiFuture ??= _ensureWifiOn(force, wait).whenComplete(() => _wifiFuture = null);
  }

  Future<bool> _ensureWifiOn(bool force, Duration wait) async {
    wifiJustEnabled = false;
    try {
      if (await _ch.invokeMethod<bool>('wifiEnabled') ?? true) return true;
      final d = _wifiDeclinedAt;
      if (!force && d != null && DateTime.now().difference(d) < const Duration(minutes: 2)) return false;
      _wifiCancel = false;
      wifiPrompt = true;
      status = 'Wi‑Fi is off. Turn it on in the panel that opened; ZapShare continues automatically.';
      notifyListeners();
      await _ch.invokeMethod('openWifiPanel');
      final end = DateTime.now().add(wait);
      while (!_wifiCancel && DateTime.now().isBefore(end)) {
        await Future.delayed(const Duration(milliseconds: 700));
        if (await _ch.invokeMethod<bool>('wifiEnabled') ?? false) {
          await Future.delayed(const Duration(milliseconds: 1500)); // let the adapter settle
          wifiJustEnabled = true;
          return true;
        }
      }
      _wifiDeclinedAt = DateTime.now();
      return false;
    } on MissingPluginException {
      return true; // old Android helper: carry on as before
    } finally {
      wifiPrompt = false;
      status = null;
      notifyListeners();
    }
  }

  String? _p2pWhy; // why Wi-Fi Direct failed (shown together with a later hotspot failure)
  bool _hsNative = false; // Windows hotspot was started by the C++ plugin
  String? note; // e.g. "Wi-Fi Direct unavailable, using a hotspot instead"

  String get modeLabel => mode == LinkMode.wifiDirect ? 'Wi‑Fi Direct group' : 'hotspot';
  String? hostIp, gateway;
  Peer? target; // receiver described by the QR code we scanned

  /// True when [id] was NOT visible before this link started (i.e. it really arrived through the link).
  bool isFresh(String id) => !_ignore.contains(id);

  bool get supported => Platform.isAndroid || Platform.isWindows;
  bool get active => state != LinkState.idle;
  bool get busy => state == LinkState.working;

  /// QR payload for the other device: everything needed to join and then reach this device.
  String get payload {
    final id = identity?.call() ?? const <String, String>{};
    final q = <String, String>{
      'v': '1',
      'ssid': ssid ?? '',
      'pass': pass ?? '',
      'sec': security,
      'mode': mode == LinkMode.wifiDirect ? (Platform.isWindows ? 'p2p-legacy' : 'p2p') : 'hotspot',
      if (hostIp != null) 'ip': hostIp!,
      if (id['port'] != null) 'port': id['port']!,
      if (id['id'] != null) 'id': id['id']!,
      if (id['name'] != null) 'name': id['name']!,
    };
    return Uri(scheme: 'zapshare', host: 'hotspot', queryParameters: q).toString();
  }

  /// Parses a scanned hotspot QR. Accepts the ZapShare format and the standard `WIFI:T:WPA;S:..;P:..;;` format.
  static Map<String, String>? parseQr(String raw) {
    if (raw.startsWith('zapshare://')) {
      final u = Uri.tryParse(raw);
      if (u == null || u.host != 'hotspot') return null;
      final m = u.queryParameters;
      if ((m['ssid'] ?? '').isEmpty) return null;
      return Map<String, String>.from(m);
    }
    if (raw.toUpperCase().startsWith('WIFI:')) {
      final out = <String, String>{};
      final body = raw.substring(5);
      final re = RegExp(r'([TSPH]):((?:\\.|[^;])*);');
      for (final m in re.allMatches(body)) {
        final v = m.group(2)!.replaceAllMapped(RegExp(r'\\(.)'), (x) => x.group(1)!);
        switch (m.group(1)) {
          case 'S': out['ssid'] = v;
          case 'P': out['pass'] = v;
          case 'T': out['sec'] = v.toUpperCase() == 'SAE' ? 'WPA3' : (v.toUpperCase() == 'NOPASS' ? 'OPEN' : 'WPA2');
        }
      }
      return (out['ssid'] ?? '').isEmpty ? null : out;
    }
    return null;
  }

  DirectLink() {
    if (Platform.isAndroid) {
      _ch.setMethodCallHandler((c) async {
        if (c.method == 'networkLost' || c.method == 'hotspotStopped') _lost();
      });
    }
  }

  // ------------------------------------------------------------------ helpers

  void clearError() {
    if (error == null && fix == null) return;
    error = null;
    fix = null;
    notifyListeners();
  }

  /// Shows a progress note without changing the link state.
  void setNote(String msg) {
    status = msg;
    notifyListeners();
  }

  /// Surfaces a failure that happened after the network was joined (the link itself stays up).
  void reportError(String msg) {
    error = msg;
    notifyListeners();
  }

  void _begin(bool host, String msg) {
    isHost = host;
    lostHost = false;
    state = LinkState.working;
    status = msg;
    error = null;
    fix = null;
    peerName = null;
    ssid = pass = null;
    hostIp = gateway = null;
    target = null;
    note = null;
    _p2pWhy = null;
    mode = LinkMode.hotspot;
    _p2pClient = false;
    _ignore = peerIds?.call() ?? {};
    notifyListeners();
  }

  void _fail(String msg, {String? fixAction}) {
    state = LinkState.idle;
    status = null;
    error = msg;
    fix = fixAction;
    notifyListeners();
  }

  void _lost() {
    if (state == LinkState.idle || state == LinkState.working) return;
    final wasHost = isHost;
    state = LinkState.idle;
    status = null;
    if (wasHost && Platform.isAndroid) {
      lostHost = true; // no error screen: the Receive screen starts the network again by itself
      error = null;
    } else {
      error = wasHost ? 'The hotspot was turned off.' : 'Disconnected from the hotspot.';
    }
    notifyListeners();
    onNetwork?.call();
  }

  void _rebindSoon() {
    // The new interface needs a moment to get an IP address; re-create the UDP socket a few times.
    for (final s in [2, 6]) {
      Future.delayed(Duration(seconds: s), () {
        if (active) onNetwork?.call();
      });
    }
  }

  /// Called by AppState whenever discovery sees a change. Only a peer that was NOT already visible
  /// before the direct link started counts, so an old Wi-Fi peer can't fake "connected".
  void peersChanged(List<String> names, Set<String> ids) {
    final fresh = ids.difference(_ignore);
    if (state == LinkState.hosting || state == LinkState.joined) {
      if (fresh.isNotEmpty) {
        state = LinkState.connected;
        peerName = names.isEmpty ? null : names.last;
        status = 'Connected${peerName == null ? '' : ' to $peerName'}';
        notifyListeners();
      }
    } else if (state == LinkState.connected && fresh.isEmpty) {
      state = isHost ? LinkState.hosting : LinkState.joined;
      status = _waiting();
      notifyListeners();
    }
  }

  String _waiting() => isHost
      ? '${mode == LinkMode.wifiDirect ? 'Wi‑Fi Direct group' : 'Hotspot'} "$ssid" is on. Waiting for the other device to join…'
      : 'Joined "$ssid". Looking for the other device…';

  // ------------------------------------------------------------------- host

  /// Receiver: bring up a temporary network the sender can join with the QR code.
  /// Wi-Fi Direct first (Android: WifiP2pManager group owner, Windows: WinRT Wi-Fi Direct group owner); if that
  /// is unavailable (no hardware/driver, busy chip, missing plugin) it falls back to a regular hotspot.
  Future<void> startHosting({bool wifiDirect = true, bool hotspotFallback = true}) async {
    if (busy) return;
    _begin(true, wifiDirect ? 'Creating Wi‑Fi Direct group…' : 'Starting hotspot…');
    if (wifiDirect) {
      if (Platform.isAndroid) await ensureWifiOn(); // Wi-Fi Direct needs the Wi-Fi switch on
      final r = await _startWifiDirectHost();
      if (r.ok) {
        mode = LinkMode.wifiDirect;
        state = LinkState.hosting;
        status = _waiting();
        notifyListeners();
        _rebindSoon();
        return;
      }
      if (r.fatal) return; // permission / location problem: already reported with a fix button
      _p2pWhy = r.msg;
      if (!hotspotFallback) {
        // Receiver is already on a Wi-Fi network: keep it, no hotspot. The normal LAN QR is shown instead.
        state = LinkState.idle;
        status = null;
        error = null;
        fix = null;
        notifyListeners();
        return;
      }
      status = 'Starting hotspot…';
      notifyListeners();
    }
    await _startHotspot();
    if (state == LinkState.idle && error != null && _p2pWhy != null) {
      error = '$error\n\nWi‑Fi Direct also failed: $_p2pWhy';
      notifyListeners();
    }
  }

  Future<({bool ok, bool fatal, String msg})> _startWifiDirectHost() async {
    ({bool ok, bool fatal, String msg}) no(String m) => (ok: false, fatal: false, msg: m);
    final name = 'DIRECT-zs-${_rand('0123456789', 4)}';
    final key = _rand('0123456789', 8);
    try {
      if (Platform.isAndroid) {
        final r = await _ch.invokeMapMethod<String, dynamic>('p2pCreateGroup', {'ssid': name, 'pass': key});
        if (r == null) return no('no answer from Android');
        if (r['ok'] != true) {
          final e = r['error'];
          if (e == 'permission_denied' || e == 'location_off') {
            _hostError(r);
            return (ok: false, fatal: true, msg: '');
          }
          return no(switch (e) {
            'unsupported' => 'this device has no Wi‑Fi Direct',
            'busy' => 'the Wi‑Fi chip is busy; turn off other hotspot/Wi‑Fi Direct sessions',
            _ => 'Android could not create the group',
          });
        }
        ssid = r['ssid'] as String?;
        pass = r['pass'] as String?;
        security = (r['security'] as String?) ?? 'WPA2';
        hostIp = (r['ip'] as String?) ?? '192.168.49.1';
        if ((ssid ?? '').isEmpty) return no('Android did not report the group name');
        return (ok: true, fatal: false, msg: '');
      }
      // Windows: the Mobile hotspot already owns the Wi-Fi radio. Starting a Wi-Fi Direct group on top of it can
      // abort or even take the whole app down inside the Wi-Fi driver, so don't touch Wi-Fi Direct in that case.
      if (await _windowsHotspotOn()) return no('the Windows Mobile hotspot is already on');
      final r = await _wd.invokeMapMethod<String, dynamic>('startGroup', {'ssid': name, 'pass': key});
      if (r == null || r['ok'] != true) return no('${r?['error'] ?? 'Windows refused to start it'}');
      for (var i = 0; i < 14; i++) {
        await Future.delayed(const Duration(milliseconds: 500));
        final st = await _wd.invokeMapMethod<String, dynamic>('status');
        final s = st?['state'];
        if (s == 'started') {
          ssid = name;
          pass = key;
          security = 'WPA2';
          hostIp = '192.168.137.1';
          return (ok: true, fatal: false, msg: '');
        }
        if (s == 'aborted') {
          try { await _wd.invokeMethod('stopGroup'); } catch (_) {}
          final e = '${st?['error'] ?? ''}';
          return no(e.isEmpty ? 'the Wi‑Fi adapter does not support it' : e);
        }
      }
      try { await _wd.invokeMethod('stopGroup'); } catch (_) {}
      return no('it did not start in time');
    } on MissingPluginException {
      return no(Platform.isAndroid ? 'Android helper not installed' : 'the Windows Wi‑Fi Direct plugin is not installed');
    } catch (e) {
      return no('$e');
    }
  }

  /// Windows: is the Mobile hotspot (internet sharing, always 192.168.137.1) switched on right now?
  static Future<bool> _windowsHotspotOn() async {
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          if (a.address == '192.168.137.1') return true;
        }
      }
    } catch (_) {}
    return false;
  }

  Future<void> _startHotspot() async {
    try {
      if (Platform.isAndroid) {
        final r = await _ch.invokeMapMethod<String, dynamic>('startHotspot');
        if (r == null || r['ok'] != true) return _hostError(r);
        ssid = r['ssid'] as String?;
        pass = r['pass'] as String?;
        security = (r['security'] as String?) ?? 'WPA2';
        hostIp = r['ip'] as String?;
        if ((ssid ?? '').isEmpty) return _fail('The hotspot started but Android did not report its name. Try again.');
        // The hotspot interface can take a moment to get its address; the QR code carries it when known.
        for (var i = 0; hostIp == null && i < 6; i++) {
          await Future.delayed(const Duration(milliseconds: 500));
          hostIp = await _ch.invokeMethod<String>('hostIp');
        }
      } else {
        await _winHost();
      }
    } on MissingPluginException {
      return _fail('Android helper not installed. Replace MainActivity.kt with the provided file and rebuild.');
    } catch (e) {
      return _fail('Could not start the hotspot: $e', fixAction: Platform.isWindows ? 'hotspot' : null);
    }
    state = LinkState.hosting;
    status = _waiting();
    notifyListeners();
    _rebindSoon();
  }

  void _hostError(Map<String, dynamic>? r) {
    switch (r?['error']) {
      case 'permission_denied':
        _fail('Permission denied. ZapShare needs the "Nearby devices" / Location permission to create a hotspot.', fixAction: 'app');
      case 'location_off':
        _fail('Turn on Location. Android requires it before an app can create a hotspot.', fixAction: 'location');
      case 'unsupported':
        _fail('This Android version cannot create a hotspot from an app. Turn on the hotspot in system settings instead.', fixAction: 'hotspot');
      default:
        final reason = r?['reason'];
        final why = switch (reason) {
          3 => 'Another hotspot/tethering mode is already active. Turn it off and try again.',
          4 => 'Hotspot is disabled on this device (policy).',
          1 => 'No Wi‑Fi channel is available right now.',
          _ => 'Android refused to start it (${r?['message'] ?? 'unknown reason'}).',
        };
        _fail('Could not start the hotspot. $why', fixAction: 'hotspot');
    }
  }

  // ------------------------------------------------------------------- join

  /// Joins the hotspot described by a scanned QR (or typed credentials) using the platform's native API.
  Future<void> join(String ssidIn, String passIn, {String sec = 'WPA2', String? ip, int? port, String? peerId, String? peerName, String? linkMode}) async {
    if (busy) return;
    final name = ssidIn.trim();
    if (name.isEmpty) return;
    passIn = wifiKey(passIn); // typed password is used as the real Wi-Fi key
    _begin(false, 'Joining "$name"…');
    if (Platform.isAndroid && !await ensureWifiOn(force: true)) {
      return _fail('Wi‑Fi is still off. Turn it on, then scan the QR code again.', fixAction: 'wifi');
    }
    ssid = name;
    pass = passIn;
    security = sec;
    String? gw;
    try {
      if (Platform.isAndroid) {
        status = 'Joining "$name"… approve the Android prompt when it appears.';
        notifyListeners();
        Map<String, dynamic>? r;
        if (linkMode == 'p2p') {
          // Receiver is an Android Wi-Fi Direct group owner: join it with the Wi-Fi Direct API (no system dialog).
          status = 'Joining Wi‑Fi Direct group "$name"…';
          notifyListeners();
          try {
            r = await _ch.invokeMapMethod<String, dynamic>('p2pConnect', {'ssid': name, 'pass': passIn, 'timeoutMs': 20000});
          } catch (_) {
            r = null;
          }
          if (r != null && r['ok'] == true) {
            _p2pClient = true;
            mode = LinkMode.wifiDirect;
          } else {
            r = null;
            note = 'Could not join through Wi‑Fi Direct; joining as a normal Wi‑Fi network instead.';
            status = 'Joining "$name"… approve the Android prompt when it appears.';
            notifyListeners();
          }
        }
        r ??= await _ch.invokeMapMethod<String, dynamic>('joinNetwork', {'ssid': name, 'pass': passIn, 'security': sec, 'timeoutMs': 40000});
        if (r == null || r['ok'] != true) {
          final manual = passIn.isEmpty
              ? ''
              : ' You can also join "$name" yourself in Wi‑Fi settings (password: $passIn), then come back: the receiver appears under Nearby devices.';
          switch (r?['error']) {
            case 'wifi_off':
              return _fail('Wi‑Fi is turned off on this phone. Turn it on, then scan the QR code again.', fixAction: 'wifi');
            case 'location_off':
              return _fail('Android needs Location turned on to find and join the receiver\'s network.$manual', fixAction: 'location');
            default:
              return _fail('Could not join "$name". Check that you tapped Connect in the Android prompt, the receiver\'s hotspot is still on and the devices are close.$manual', fixAction: 'wifi');
          }
        }
        gw = r['gateway'] as String?;
      } else {
        await _winJoin(name, passIn);
      }
    } on MissingPluginException {
      return _fail('Android helper not installed. Replace MainActivity.kt with the provided file and rebuild.');
    } catch (e) {
      return _fail('Could not join "$name": $e', fixAction: 'wifi');
    }
    gateway = gw;
    final addr = gw ?? ip;
    target = addr == null
        ? null
        : Peer(id: peerId ?? 'hotspot', name: peerName ?? 'Receiver', ip: addr, kind: DeviceKind.phone, port: port ?? 45455);
    state = LinkState.joined;
    status = _waiting();
    notifyListeners();
    _rebindSoon();
    unawaited(onJoined?.call(target));
  }

  // ------------------------------------------------------------- disconnect

  Future<void> disconnect() async {
    if (state == LinkState.idle) return;
    _wifiCancel = true;
    final host = isHost;
    final name = ssid;
    final viaP2p = mode == LinkMode.wifiDirect;
    final p2pClient = _p2pClient;
    state = LinkState.idle;
    status = null;
    error = null;
    fix = null;
    notifyListeners();
    try {
      if (Platform.isAndroid) {
        if (host ? viaP2p : p2pClient) {
          await _ch.invokeMethod('p2pRemoveGroup');
        } else {
          await _ch.invokeMethod(host ? 'stopHotspot' : 'leaveNetwork');
        }
      } else if (host) {
        if (viaP2p) {
          await _wd.invokeMethod('stopGroup');
        } else {
          await _winStopHost();
        }
      } else if (name != null) {
        await Process.run('netsh', ['wlan', 'delete', 'profile', 'name=$name']);
        if (_prevSsid != null) await Process.run('netsh', ['wlan', 'connect', 'name=$_prevSsid']);
      }
    } catch (_) {}
    ssid = pass = null;
    _prevSsid = null;
    await Future.delayed(const Duration(seconds: 2)); // let the previous network come back
    await onNetwork?.call();
  }

  // ---------------------------------------------------------------- Windows

  /// Wi-Fi (WPA2) needs at least 8 characters, so the generated password is a random 8-digit PIN used as-is:
  /// what people see, type and scan is always the real Wi-Fi key.
  static String wifiKey(String input) => input.trim();

  /// Kept for callers: the password is never shortened any more, so this returns the key unchanged.
  static String shortPass(String key) => key;

  /// Password for display (the full 8-digit key).
  String get shownPass => pass ?? '';

  /// Always false: there is no separate short form of the password any more.
  bool get hasShortPass => false;

  static String _rand(String chars, int n) {
    final r = Random.secure();
    return List.generate(n, (_) => chars[r.nextInt(chars.length)]).join();
  }

  /// One PowerShell script that starts/stops the Windows Mobile Hotspot. The PowerShell WinRT projection is
  /// tried first; on Windows builds where it lacks the tethering factory method (the error "does not contain a
  /// method named 'CreateFromConnectionProfile'") the same calls are made from a small compiled C# helper.
  static const _tetherScript = r'''
$ErrorActionPreference = 'Stop'
$action = '@@ACTION@@'
$name = '@@NAME@@'
$key = '@@KEY@@'
$done = $false
$e1 = ''
$e2 = ''
try {
  Add-Type -AssemblyName System.Runtime.WindowsRuntime
  $asOp = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
  $asAct = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' })[0]
  function AwaitOp($op, $type) { $t = $asOp.MakeGenericMethod($type).Invoke($null, @($op)); $t.Wait(-1) | Out-Null; $t.Result }
  function AwaitAct($op) { $t = $asAct.Invoke($null, @($op)); $t.Wait(-1) | Out-Null }
  $ni = [Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime]
  $null = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime]
  $prof = $ni::GetInternetConnectionProfile()
  if ($prof -eq $null) { $prof = $ni::GetConnectionProfiles() | Select-Object -First 1 }
  if ($prof -eq $null) { Write-Output 'ERR:Windows has no network profile to share. Turn Wi-Fi on first.'; exit 2 }
  $mgr = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($prof)
  $resType = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime]
  if ($action -eq 'stop') {
    if ($mgr.TetheringOperationalState -eq 'On') { AwaitOp ($mgr.StopTetheringAsync()) $resType | Out-Null }
    Write-Output 'OK|stopped'
  } else {
    try {
      $cfg = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringAccessPointConfiguration, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime]::new()
      $cfg.Ssid = $name
      $cfg.Passphrase = $key
      AwaitAct ($mgr.ConfigureAccessPointAsync($cfg))
    } catch { }
    if ($mgr.TetheringOperationalState -ne 'On') {
      $r = AwaitOp ($mgr.StartTetheringAsync()) $resType
      if ($r.Status -ne 'Success') { Write-Output ('ERR:start failed: ' + $r.Status + ' ' + $r.AdditionalErrorMessage); exit 3 }
    }
    $c = $mgr.GetCurrentAccessPointConfiguration()
    Write-Output ('OK|' + $c.Ssid + '|' + $c.Passphrase)
  }
  $done = $true
} catch { $e1 = $_.Exception.Message }

if (-not $done) {
  try {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $w = Join-Path $env:windir 'System32\WinMetadata'
    $code = @"
using System;
using Windows.Networking.Connectivity;
using Windows.Networking.NetworkOperators;
public static class ZapTether {
  public static string Run(string action, string ssid, string pass) {
    ConnectionProfile prof = NetworkInformation.GetInternetConnectionProfile();
    if (prof == null) { foreach (var p in NetworkInformation.GetConnectionProfiles()) { prof = p; break; } }
    if (prof == null) return "ERR:Windows has no network profile to share. Turn Wi-Fi on first.";
    var mgr = NetworkOperatorTetheringManager.CreateFromConnectionProfile(prof);
    if (action == "stop") {
      if (mgr.TetheringOperationalState == TetheringOperationalState.On) mgr.StopTetheringAsync().AsTask().Wait();
      return "OK|stopped";
    }
    try {
      var cfg = new NetworkOperatorTetheringAccessPointConfiguration();
      cfg.Ssid = ssid; cfg.Passphrase = pass;
      mgr.ConfigureAccessPointAsync(cfg).AsTask().Wait();
    } catch (Exception) { }
    if (mgr.TetheringOperationalState != TetheringOperationalState.On) {
      var r = mgr.StartTetheringAsync().AsTask().Result;
      if (r.Status != TetheringOperationStatus.Success) return "ERR:start failed: " + r.Status + " " + r.AdditionalErrorMessage;
    }
    var c = mgr.GetCurrentAccessPointConfiguration();
    return "OK|" + c.Ssid + "|" + c.Passphrase;
  }
}
"@
    Add-Type -TypeDefinition $code -ReferencedAssemblies @('System.Runtime.WindowsRuntime', (Join-Path $w 'Windows.Networking.winmd'), (Join-Path $w 'Windows.Foundation.winmd'), 'System.Runtime')
    Write-Output ([ZapTether]::Run($action, $name, $key))
    $done = $true
  } catch { $e2 = $_.Exception.Message }
}
if (-not $done) { Write-Output ('ERR:' + $e1 + ' / ' + $e2); exit 1 }
''';

  Future<String> _ps(String action, {String name = '', String key = ''}) async {
    final f = File(p.join((await getTemporaryDirectory()).path, 'zapshare_hotspot.ps1'));
    await f.writeAsString(_tetherScript.replaceAll('@@ACTION@@', action).replaceAll('@@NAME@@', name).replaceAll('@@KEY@@', key));
    try {
      final r = await Process.run('powershell', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', f.path]);
      return '${r.stdout}${r.stderr}'.trim();
    } finally {
      try {
        await f.delete(); // contains the hotspot password
      } catch (_) {}
    }
  }

  Future<void> _winHost() async {
    final name = 'ZapShare-${_rand('0123456789', 4)}';
    final key = _rand('0123456789', 8);

    // 1) Native plugin (C++/WinRT). Authoritative when installed: its error is reported as is.
    try {
      final r = await _wd.invokeMapMethod<String, dynamic>('startHotspot', {'ssid': name, 'pass': key});
      if (r == null || r['ok'] != true) throw '${r?['error'] ?? 'Windows refused to start the hotspot.'}';
      for (var i = 0; i < 40; i++) {
        await Future.delayed(const Duration(milliseconds: 500));
        final st = await _wd.invokeMapMethod<String, dynamic>('hotspotStatus');
        final s = st?['state'];
        if (s == 'on') {
          _hsNative = true;
          ssid = ('${st?['ssid'] ?? ''}').isEmpty ? name : '${st!['ssid']}';
          pass = ('${st?['pass'] ?? ''}').isEmpty ? key : '${st!['pass']}';
          security = 'WPA2';
          hostIp = '192.168.137.1';
          return;
        }
        if (s == 'error') throw '${st?['error'] ?? 'Windows could not start the hotspot.'}';
      }
      throw 'The Windows hotspot did not start in time.';
    } on MissingPluginException {
      // plugin not installed: fall through to the PowerShell method below
    }

    // 2) PowerShell fallback (no plugin).
    final out = await _ps('start', name: name, key: key);
    final line = out.split('\n').map((l) => l.trim()).firstWhere((l) => l.startsWith('OK|'), orElse: () => '');
    if (line.isEmpty) {
      if (out.toLowerCase().contains('no network profile')) {
        throw 'Windows cannot create a hotspot while it has no Wi‑Fi or Ethernet connection (a Windows restriction). '
            'Create the hotspot on the phone instead, then join it from this PC.';
      }
      final msg = out.replaceAll(RegExp(r'\s+'), ' ').trim();
      throw msg.isEmpty ? 'Windows refused to start the hotspot.' : (msg.length > 300 ? '${msg.substring(0, 300)}…' : msg);
    }
    final parts = line.split('|');
    ssid = parts.length > 1 && parts[1].isNotEmpty ? parts[1] : name;
    pass = parts.length > 2 && parts[2].isNotEmpty ? parts[2] : key;
    security = 'WPA2';
    hostIp = '192.168.137.1';
  }

  Future<void> _winStopHost() async {
    try {
      if (_hsNative) {
        _hsNative = false;
        await _wd.invokeMethod('stopHotspot');
      } else {
        await _ps('stop');
      }
    } catch (_) {}
  }

  /// Fallback when the app cannot control the Windows hotspot: the person turns on Windows' own Mobile hotspot
  /// and types the name/password it shows; the QR code is then generated from those.
  void useManualHotspot(String name, String key) {
    final n = name.trim();
    if (n.isEmpty) return;
    _begin(true, 'Hotspot "$n"');
    ssid = n;
    pass = wifiKey(key);
    security = 'WPA2';
    hostIp = '192.168.137.1';
    state = LinkState.hosting;
    status = _waiting();
    notifyListeners();
    _rebindSoon();
  }

  Future<String?> _winCurrentSsid() async {
    final r = await Process.run('netsh', ['wlan', 'show', 'interfaces']);
    final out = r.stdout.toString();
    if (!RegExp(r'^\s*State\s*:\s*connected', multiLine: true, caseSensitive: false).hasMatch(out)) return null;
    return RegExp(r'^\s*SSID\s*:\s*(.+)$', multiLine: true).firstMatch(out)?.group(1)?.trim();
  }

  static String _x(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll("'", '&apos;');

  Future<void> _winJoin(String name, String key) async {
    final cur = await _winCurrentSsid();
    _prevSsid = cur == name ? null : cur;
    final xml = '<?xml version="1.0"?>'
        '<WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1">'
        '<name>${_x(name)}</name><SSIDConfig><SSID><name>${_x(name)}</name></SSID></SSIDConfig>'
        '<connectionType>ESS</connectionType><connectionMode>manual</connectionMode>'
        '<MSM><security><authEncryption><authentication>WPA2PSK</authentication><encryption>AES</encryption><useOneX>false</useOneX></authEncryption>'
        '<sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>${_x(key)}</keyMaterial></sharedKey></security></MSM>'
        '</WLANProfile>';
    final f = File(p.join((await getTemporaryDirectory()).path, 'zapshare_wlan.xml'));
    await f.writeAsString(xml);
    try {
      var r = await Process.run('netsh', ['wlan', 'add', 'profile', 'filename=${f.path}', 'user=current']);
      if (r.exitCode != 0) throw '${r.stdout}'.trim().isEmpty ? 'No Wi‑Fi adapter found.' : '${r.stdout}'.trim();
      r = await Process.run('netsh', ['wlan', 'connect', 'name=$name', 'ssid=$name']);
      if (r.exitCode != 0) throw '${r.stdout}'.trim();
      for (var i = 0; i < 30; i++) {
        await Future.delayed(const Duration(seconds: 1));
        if (await _winCurrentSsid() == name) return;
      }
      throw 'Timed out. Is the hotspot on and in range?';
    } finally {
      try {
        await f.delete(); // contains the password
      } catch (_) {}
    }
  }
}
