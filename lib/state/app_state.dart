import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/utils.dart';
import '../models/models.dart';
import '../services/connection_manager.dart';
import '../services/device_library.dart';
import '../services/direct_link.dart';
import '../services/discovery_service.dart';
import '../services/transfer_service.dart';

/// Returns a real filesystem path for a picked file. On Android the picker hands back
/// content:// entries (no usable path), so those are streamed into the app cache first.
Future<String?> materializePicked(PlatformFile f) async {
  final path = f.path;
  if (path != null && File(path).existsSync()) return path;
  try {
    final dir = Directory(p.join((await getTemporaryDirectory()).path, 'picked', '${DateTime.now().microsecondsSinceEpoch}'));
    await dir.create(recursive: true);
    final out = File(p.join(dir.path, f.name));
    final sink = out.openWrite();
    await for (final c in f.readAsByteStream()) {
      sink.add(c);
    }
    await sink.close();
    return out.path;
  } catch (_) {
    return null;
  }
}

class AppState extends ChangeNotifier {
  late SharedPreferences prefs;
  final discovery = DiscoveryService();
  final transfer = TransferService();
  final library = DeviceLibrary();
  final direct = DirectLink();
  late final ConnectionManager connection = ConnectionManager(direct: direct, discovery: discovery, transfers: () => transfers, notify: notifyListeners);

  String deviceId = '', deviceName = '', downloadDir = '';
  String displayName = '';
  String? avatarPath;
  /// Small (256x256 PNG) copy of the profile picture that is sent to nearby devices, and its hash ('' = none).
  Uint8List? _shareAvatar;
  String avatarHash = '';
  bool onboarded = false;
  /// Android: the one-time "allow access to files" step that follows the profile step has been completed or skipped.
  bool storageStepDone = true;
  ThemeMode themeMode = ThemeMode.system;
  String? localIp, startupError;

  // Send selection
  final List<PickedFile> files = [];
  final Set<String> checked = {};
  final List<TransferItem> transfers = [];
  List<HistoryEntry> history = [];

  IncomingOffer? pending;
  Completer<bool>? _pendingC;

  int _tab = 0;
  int get tab => _tab;
  set tab(int v) {
    // Android and Windows: going back to Home clears the selected files.
    if (v == 0 && _tab != 0 && (Platform.isAndroid || Platform.isWindows)) {
      files.clear();
      checked.clear();
    }
    _tab = v;
    notifyListeners();
  }

  bool get isDesktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  Future<void> init() async {
    prefs = await SharedPreferences.getInstance();
    deviceId = prefs.getString('id') ?? newId();
    prefs.setString('id', deviceId);
    deviceName = prefs.getString('name') ?? await detectDeviceName();
    displayName = prefs.getString('user') ?? '';
    avatarPath = prefs.getString('avatar');
    await _buildShareAvatar();
    onboarded = prefs.getBool('onboarded') ?? false;
    storageStepDone = !Platform.isAndroid || (prefs.getBool('storage_step') ?? false);
    var savedDir = prefs.getString('dir');
    // Older builds saved into the hidden Android/data folder; move those to the new default.
    if (Platform.isAndroid && savedDir != null && savedDir.contains('/Android/data/')) savedDir = null;
    downloadDir = savedDir ?? await _defaultDir();
    themeMode = ThemeMode.values[prefs.getInt('theme') ?? 0];
    try {
      history = (jsonDecode(prefs.getString('history') ?? '[]') as List).map((e) => HistoryEntry.fromJson(e)).toList();
    } catch (_) {}

    // Check file access + start scanning right away so the Send page is ready when opened.
    if (Platform.isAndroid) unawaited(library.init());

    transfer
      ..selfId = deviceId
      ..selfName = (() => displayName.isEmpty ? deviceName : displayName)
      ..downloadDir = (() => downloadDir)
      ..onOffer = _onOffer
      ..onHello = ((m, ip) => discovery.ingest(m, ip))
      ..avatarBytes = (() => _shareAvatar)
      ..onItem = ((i) {
        // A new batch starts: drop finished items of earlier batches (they stay in History).
        // Anything still running keeps its card.
        if (!transfers.any((t) => t.session == i.session)) {
          transfers.removeWhere((t) => t.session != i.session && !t.running);
        }
        transfers.insert(0, i);
        // A new incoming batch: show the transfers view on this device too.
        if (!i.outgoing && _viewedIn.add(i.session)) requestTransferView();
        notifyListeners();
      })
      ..onDone = _record;
    direct
      ..identity = (() => {'id': deviceId, 'name': deviceName, 'port': '${TransferService.port}'})
      ..onJoined = _onJoinedHotspot
      ..peerIds = (() => discovery.peers.keys.toSet())
      ..onNetwork = (() async {
        await discovery.rebind();
        await refreshIp();
      })
      ..addListener(() {
        if (direct.state == LinkState.idle) _autoSend = false;
        final st = direct.state;
        if (st == LinkState.connected && _prevLink != LinkState.connected) {
          // Receiver joined the PC's network and the PC is visible: show the transfers right away.
          if (!direct.isHost && connection.role == ConnRole.receive) requestTransferView(clear: true);
        }
        if (st != LinkState.connected) _hostSentTo = null;
        _prevLink = st;
        notifyListeners();
      });
    discovery.receivingNow = () => acceptingFiles;
    discovery.onChange = () {
      direct.peersChanged(discovery.peers.values.map((p) => p.name).toList(), discovery.peers.keys.toSet());
      // Auto-send is ONLY for the device that just joined/created our temporary link, never for any other device.
      if (_autoSend) {
        final p = _linkPeer();
        if (p != null) unawaited(_autoSendTo(p));
      }
      _autoSendAsHost();
      notifyListeners();
    };
    try {
      await transfer.start();
      await discovery.start(id: deviceId, name: () => deviceName, user: () => displayName, avatarHash: () => avatarHash, kind: isDesktop ? DeviceKind.desktop : DeviceKind.phone, tcpPort: TransferService.port);
    } catch (e) {
      startupError = 'Could not open network ports ($e). Allow ZapShare through the firewall.';
    }
    await refreshIp();
    Timer.periodic(const Duration(seconds: 10), (_) => refreshIp());
    connection.start();
  }

  Future<void> refreshIp() async {
    final ip = await DiscoveryService.localIp();
    if (ip != localIp) {
      localIp = ip;
      notifyListeners();
    }
  }

  // ------------------------------------------------------------------ profile

  Future<String> detectDeviceName() async {
    try {
      final info = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final a = await info.androidInfo;
        final m = a.model, b = a.manufacturer;
        final brand = b.isEmpty ? b : b[0].toUpperCase() + b.substring(1);
        return m.toLowerCase().startsWith(b.toLowerCase()) ? m : '$brand $m'.trim();
      }
      if (Platform.isWindows) return (await info.windowsInfo).computerName;
    } catch (_) {}
    return Platform.localHostname;
  }

  /// True when a saved profile picture exists on disk; otherwise the UI shows the default avatar.
  String? get validAvatar => (avatarPath != null && File(avatarPath!).existsSync()) ? avatarPath : null;

  Future<void> _deleteAvatar() async {
    final old = avatarPath;
    avatarPath = null;
    prefs.remove('avatar');
    try {
      if (old != null && await File(old).exists()) await File(old).delete();
    } catch (_) {}
  }

  /// Copies the picked image into app storage so it survives the original being moved/deleted.
  Future<void> _storeAvatar(String source) async {
    final dir = Directory(p.join((await getApplicationSupportDirectory()).path, 'profile'));
    await dir.create(recursive: true);
    final dest = p.join(dir.path, 'avatar_${DateTime.now().millisecondsSinceEpoch}${p.extension(source)}');
    await File(source).copy(dest);
    await _deleteAvatar();
    avatarPath = dest;
    prefs.setString('avatar', dest);
  }

  /// Builds the small picture other devices download: centre-cropped 256x256 PNG (a few tens of KB), plus its hash.
  /// The hash goes into every discovery beacon so peers only download again when the picture really changed.
  Future<void> _buildShareAvatar() async {
    _shareAvatar = null;
    avatarHash = '';
    final path = validAvatar;
    if (path == null) return;
    try {
      final src = await File(path).readAsBytes();
      final buf = await ui.ImmutableBuffer.fromUint8List(src);
      final desc = await ui.ImageDescriptor.encoded(buf);
      final landscape = desc.width >= desc.height;
      final codec = await desc.instantiateCodec(targetWidth: landscape ? null : 256, targetHeight: landscape ? 256 : null);
      final img = (await codec.getNextFrame()).image;
      final side = (img.width < img.height ? img.width : img.height).toDouble();
      final rec = ui.PictureRecorder();
      ui.Canvas(rec).drawImageRect(
        img,
        ui.Rect.fromLTWH((img.width - side) / 2, (img.height - side) / 2, side, side),
        const ui.Rect.fromLTWH(0, 0, 256, 256),
        ui.Paint()..filterQuality = ui.FilterQuality.high,
      );
      final out = await rec.endRecording().toImage(256, 256);
      final data = await out.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return;
      final bytes = data.buffer.asUint8List();
      if (bytes.length > 400 * 1024) return; // never exceed what peers accept
      _shareAvatar = bytes;
      avatarHash = md5.convert(bytes).toString();
    } catch (_) {
      // Unsupported/corrupt image: it still shows locally, it just is not shared.
    }
  }

  /// Ends the Android file-access step (granted or skipped) and, when access was granted, starts scanning right away.
  Future<void> finishStorageStep({bool scan = true}) async {
    if (storageStepDone) return;
    storageStepDone = true;
    prefs.setBool('storage_step', true);
    notifyListeners();
    if (scan && Platform.isAndroid) unawaited(library.init());
  }

  Future<void> saveProfile({required String user, required String device, String? newAvatar, bool removeAvatar = false}) async {
    displayName = user.trim();
    deviceName = device.trim();
    prefs.setString('user', displayName);
    prefs.setString('name', deviceName);
    if (removeAvatar) await _deleteAvatar();
    if (newAvatar != null) await _storeAvatar(newAvatar);
    if (removeAvatar || newAvatar != null) await _buildShareAvatar();
    onboarded = true;
    prefs.setBool('onboarded', true);
    discovery.announce();
    notifyListeners();
  }

  Future<String> _defaultDir() async {
    if (Platform.isAndroid) return '/storage/emulated/0/ZapShare';
    Directory? d = Platform.isAndroid ? await getExternalStorageDirectory() : await getDownloadsDirectory();
    d ??= await getApplicationDocumentsDirectory();
    return p.join(d.path, 'ZapShare');
  }

  // ---------------------------------------------------------------- selection

  Future<void> pickFiles(FileCategory? cat) async {
    var type = FileType.any;
    List<String>? ext;
    switch (cat) {
      case FileCategory.image: type = FileType.image;
      case FileCategory.video: type = FileType.video;
      case FileCategory.audio: type = FileType.audio;
      case FileCategory.document:
        type = FileType.custom;
        ext = ['pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt', 'csv', 'rtf', 'md'];
      case FileCategory.apk:
        type = FileType.custom;
        ext = ['apk', 'xapk', 'apks'];
      case FileCategory.archive:
        type = FileType.custom;
        ext = ['zip', 'rar', '7z', 'tar', 'gz'];
      default:
    }
    final r = await FilePicker.pickFiles(type: type, allowedExtensions: ext);
    if (r.isEmpty) return;
    final paths = <String>[];
    for (final f in r) {
      final path = await materializePicked(f);
      if (path != null) paths.add(path);
    }
    await addPaths(paths);
  }

  // ------------------------------------------------- desktop (Windows) selection

  String _key(String path) => Platform.isWindows ? p.normalize(path).toLowerCase() : p.normalize(path);

  /// Adds files (folders are expanded recursively). Only reads file *metadata*, never contents.
  /// Returns how many entries were skipped as duplicates.
  Future<int> addPaths(Iterable<String> paths) async {
    var dup = 0;
    final known = files.map((f) => _key(f.path)).toSet();
    for (final raw in paths) {
      final found = <String>[];
      try {
        final t = await FileSystemEntity.type(raw);
        if (t == FileSystemEntityType.directory) {
          await for (final e in Directory(raw).list(recursive: true, followLinks: false)) {
            if (e is File) found.add(e.path);
          }
        } else if (t == FileSystemEntityType.file) {
          found.add(raw);
        }
      } catch (_) {}
      for (final path in found) {
        if (!known.add(_key(path))) {
          dup++;
          continue;
        }
        try {
          files.add(PickedFile(path, p.basename(path), await File(path).length()));
          checked.add(path);
        } catch (_) {}
      }
    }
    notifyListeners();
    return dup;
  }

  /// Native Windows Explorer dialog (Ctrl/Shift multi-select built in). Returns null if cancelled.
  Future<int?> pickNative({String? initialDir}) async {
    final r = await FilePicker.pickFiles(
      type: FileType.any,
      initialDirectory: initialDir,
      dialogTitle: 'Select files to send',
    );
    if (r.isEmpty) return null;
    final paths = <String>[];
    for (final f in r) {
      final path = await materializePicked(f);
      if (path != null) paths.add(path);
    }
    return addPaths(paths);
  }

  bool isPicked(String path) => checked.contains(path);

  /// Select/deselect one file from the in-app browser (no file I/O).
  void togglePick(String path, String name, int size) {
    if (checked.contains(path)) {
      files.removeWhere((f) => f.path == path);
      checked.remove(path);
    } else {
      if (!files.any((f) => f.path == path)) files.add(PickedFile(path, name, size));
      checked.add(path);
    }
    notifyListeners();
  }

  void clearAll() {
    files.clear();
    checked.clear();
    notifyListeners();
  }

  void removePaths(Set<String> paths) {
    files.removeWhere((f) => paths.contains(f.path));
    checked.removeAll(paths);
    notifyListeners();
  }

  int get checkedSize => files.where((f) => checked.contains(f.path)).fold(0, (a, f) => a + f.size);
  void toggle(String path) {
    checked.contains(path) ? checked.remove(path) : checked.add(path);
    notifyListeners();
  }
  void checkAll(Iterable<PickedFile> l) {
    checked.addAll(l.map((f) => f.path));
    notifyListeners();
  }
  void uncheckAll() {
    checked.clear();
    notifyListeners();
  }
  void removeFile(PickedFile f) {
    files.remove(f);
    checked.remove(f.path);
    notifyListeners();
  }

  // ----------------------------------------------------------------- transfer

  bool _sendBusy = false;

  // ---- transfers view (no nav tab: it opens as its own screen while files are moving)
  final Set<String> _viewedIn = {};
  int transferViewTick = 0;
  bool transferViewClear = false;
  void requestTransferView({bool clear = false}) {
    transferViewClear = clear;
    transferViewTick++;
    notifyListeners();
  }

  // ---- "Send more"
  bool sendMoreBusy = false;
  String? sendMoreError;
  Peer? get lastPeer {
    for (final t in transfers) {
      if (t.outgoing && t.peer != null) return t.peer;
    }
    return null;
  }

  void dismissSendMoreError() {
    sendMoreError = null;
    notifyListeners();
  }

  /// Pick more files and send them to the same device, even while earlier files are still transferring.
  Future<void> sendMore() async {
    final peer = lastPeer;
    if (peer == null || sendMoreBusy) return;
    sendMoreBusy = true;
    sendMoreError = null;
    notifyListeners();
    try {
      final before = Set<String>.from(checked); // files already selected / being sent
      if (Platform.isWindows) {
        await pickNative();
      } else {
        await pickFiles(null);
      }
      final fresh = files.where((f) => checked.contains(f.path) && !before.contains(f.path)).toList();
      if (fresh.isNotEmpty) await transfer.send(peer, fresh);
    } catch (e) {
      sendMoreError = '$e'.replaceFirst('Exception: ', '');
    } finally {
      sendMoreBusy = false;
      notifyListeners();
    }
  }

  // Sender created the hotspot and the receiver joined it: send the selected files by itself.
  LinkState? _prevLink;
  String? _hostSentTo;
  /// The receiver that arrived through our temporary link: ready to receive, NOT visible before the link started,
  /// and (when the QR told us who it is) matching that device. Returns null when there is no such device, so a
  /// random device on the same Wi-Fi can never become an automatic target.
  Peer? _linkPeer() {
    if (direct.state != LinkState.joined && direct.state != LinkState.connected) return null;
    final c = discovery.receivers.where((p) => direct.isFresh(p.id)).toList();
    if (c.isEmpty) return null;
    final want = direct.target?.id;
    if (want != null && want != 'hotspot' && want != 'qr') {
      final m = c.where((p) => p.id == want);
      if (m.isNotEmpty) return m.last;
    }
    final byName = direct.peerName == null ? <Peer>[] : c.where((p) => p.name == direct.peerName).toList();
    return byName.isNotEmpty ? byName.last : c.last;
  }

  void _autoSendAsHost() {
    if (!direct.isHost || direct.state != LinkState.connected || connection.role != ConnRole.send) return;
    if (_autoRunning || _sendBusy) return;
    if (files.where((f) => checked.contains(f.path)).isEmpty) return;
    final peer = _linkPeer();
    if (peer == null) return;
    if (_hostSentTo == peer.id) return;
    _hostSentTo = peer.id;
    _autoSend = true;
    unawaited(_autoSendTo(peer));
  }

  // Sender joined the receiver's hotspot: connect to the receiver and start the normal transfer by itself.
  bool _autoSend = false, _autoRunning = false;

  Future<void> _onJoinedHotspot(Peer? peer) async {
    if (connection.role == ConnRole.receive) {
      // Receiving phone joined the PC's hotspot: nothing to send, the PC will send the files.
      direct.setNote('Connected to the PC. Waiting for the files\u2026');
      return;
    }
    if (connection.role != ConnRole.send) return; // auto-send only belongs to the Send flow
    _autoSend = true;
    if (peer != null) {
      await _autoSendTo(peer);
    } // else: the discovery listener starts it as soon as the receiver of this link is seen
    Future.delayed(const Duration(seconds: 25), () {
      if (_autoSend && !_autoRunning) {
        _autoSend = false; // never leave auto-send armed: it must not fire at a random device later
        if (direct.state == LinkState.joined) {
          direct.reportError('Joined the hotspot, but the receiver was not found. Keep ZapShare open on the receiver\'s Receive screen and try again.');
        }
      }
    });
  }

  Future<void> _autoSendTo(Peer peer) async {
    if (_autoRunning || !_autoSend) return;
    if (files.where((f) => checked.contains(f.path)).isEmpty) {
      _autoSend = false;
      direct.setNote('Connected. Select files to send, then pick the receiver under Nearby devices.');
      return;
    }
    _autoRunning = true;
    String? last;
    try {
      // The receiver's TCP server may need a moment after the interface comes up: retry for ~20 s.
      for (var i = 0; i < 10 && _autoSend; i++) {
        try {
          direct.setNote('Connected to the hotspot. Contacting ${peer.name}…');
          await sendTo(peer);
          _autoSend = false;
          notifyListeners();
          return;
        } catch (e) {
          last = '$e';
          if (last.contains('declined')) break;
          await Future.delayed(const Duration(seconds: 2));
        }
      }
      if (_autoSend) {
        _autoSend = false;
        direct.reportError(last ?? 'Could not reach the receiver.');
      }
    } finally {
      _autoRunning = false;
    }
  }

  void cancelAutoSend() => _autoSend = false;

  Future<void> sendTo(Peer peer) async {
    if (_sendBusy) throw 'A connection attempt is already in progress';
    _sendBusy = true;
    try {
      final sel = files.where((f) => checked.contains(f.path)).toList();
      if (sel.isEmpty) throw 'Select at least one file first';
      final err = await connection.probe(peer); // is the destination really reachable?
      if (err != null) throw err;
      await transfer.send(peer, sel); // returns once the receiver accepted
      requestTransferView(clear: true); // close the connect screens, show the transfers
    } finally {
      _sendBusy = false;
    }
  }

  /// True while the Transfers screen is on screen (set by that screen itself).
  bool transferScreenOpen = false;

  void setTransferScreenOpen(bool open) {
    if (transferScreenOpen == open) return;
    transferScreenOpen = open;
    _announceVisibility();
  }

  /// Tell nearby devices right away that this device became (in)visible. A single UDP broadcast can be lost,
  /// so it is repeated a few times.
  void _announceVisibility() {
    discovery.announce();
    for (final ms in [250, 700, 1400]) {
      Future.delayed(Duration(milliseconds: ms), discovery.announce);
    }
  }

  /// Is this device listed under "Nearby devices" on other devices? ONLY while the Receive screen or the
  /// Transfers screen is open. Everywhere else (Home, Files, Settings, Send, ...) it is hidden and refuses offers.
  bool get acceptingFiles => connection.role == ConnRole.receive || transferScreenOpen;

  /// Incoming transfers start immediately (no accept/decline prompt) but ONLY while this device is receiving.
  Future<bool> _onOffer(IncomingOffer o) => Future.value(acceptingFiles);

  Future<void> cancelItem(TransferItem it) async {
    final wasWaiting = it.status == TStatus.waiting;
    if (!wasWaiting) await transfer.notifyCancel(it); // so the other device says "Cancelled", not "Connection lost"
    it.cancel();
    if (!it.outgoing && it.path.isNotEmpty) {
      try {
        File('${it.path}.part').deleteSync(); // drop the incomplete download
      } catch (_) {}
    }
    if (wasWaiting) _record(it);
  }

  void _record(TransferItem it) {
    if (it.recorded) return;
    it.recorded = true;
    // Sent successfully -> take the file off the selection list.
    if (it.outgoing && it.status == TStatus.done) {
      files.removeWhere((f) => f.path == it.path);
      checked.remove(it.path);
    }
    history.insert(0, HistoryEntry(it.name, it.peerName, it.status.name, it.path, it.size, it.outgoing, DateTime.now()));
    if (history.length > 300) history = history.sublist(0, 300);
    prefs.setString('history', jsonEncode(history.map((e) => e.toJson()).toList()));
    notifyListeners();
  }

  /// Only the most recent transfer batch of each direction is shown (older ones stay in History).
  List<TransferItem> get latestTransfers {
    String? outS, inS;
    final live = <String>{};
    for (final t in transfers) {
      if (t.running) live.add(t.session);
      if (t.outgoing) { outS ??= t.session; } else { inS ??= t.session; }
    }
    return transfers.where((t) => live.contains(t.session) || (t.outgoing ? t.session == outS : t.session == inS)).toList();
  }

  void clearFinished() {
    transfers.removeWhere((t) => !t.running);
    notifyListeners();
  }
  void clearHistory() {
    history.clear();
    prefs.remove('history');
    notifyListeners();
  }

  // ----------------------------------------------------------------- settings

  void setName(String n) {
    deviceName = n.trim().isEmpty ? deviceName : n.trim();
    prefs.setString('name', deviceName);
    discovery.announce();
    notifyListeners();
  }
  void setDir(String d) {
    downloadDir = d;
    prefs.setString('dir', d);
    notifyListeners();
  }
  void setTheme(ThemeMode m) {
    themeMode = m;
    prefs.setInt('theme', m.index);
    notifyListeners();
  }
  Peer? parsePeer(String input) {
    final t = input.trim();
    if (t.isEmpty) return null;
    final parts = t.split(':');
    final port = parts.length > 1 ? int.tryParse(parts[1]) : TransferService.port;
    if (port == null) return null;
    return Peer(id: 'manual', name: parts[0], ip: parts[0], kind: DeviceKind.phone, port: port);
  }
}
