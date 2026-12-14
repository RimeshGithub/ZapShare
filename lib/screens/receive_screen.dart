import '../widgets/instant_route.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../core/theme.dart';
import '../services/connection_manager.dart';
import '../services/direct_link.dart';
import '../services/transfer_service.dart';
import '../state/app_state.dart';
import '../widgets/direct_connect_button.dart';
import '../widgets/file_access_gate.dart';
import '../widgets/profile_widgets.dart';
import '../widgets/ui.dart';
import '../widgets/widgets.dart';
import 'direct_screen.dart';
import 'connect_pc_screen.dart';

class ReceiveScreen extends StatefulWidget {
  const ReceiveScreen({super.key});
  @override
  State<ReceiveScreen> createState() => _ReceiveScreenState();
}

class _ReceiveScreenState extends State<ReceiveScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat(reverse: true);
  late final AppState _app;
  Timer? _wifiWatch;
  final _scroll = ScrollController();

  /// After "Other ways to connect" opens, scroll down so everything inside it is visible.
  void _scrollToBottom(bool open) {
    if (!open) return;
    Future.delayed(const Duration(milliseconds: 250), () {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    });
  }

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    // Check for a shared network, then start Wi-Fi Direct (falling back to a hotspot) automatically.
    WidgetsBinding.instance.addPostFrameCallback((_) => _startReceivingAndHost());
    _app.direct.addListener(_onLink);
    // Android: if Wi-Fi gets switched off while receiving, go back Home and tell the person.
    if (Platform.isAndroid) {
      _wifiWatch = Timer.periodic(const Duration(seconds: 2), (_) async {
        if (!mounted || await _app.direct.wifiIsOn() || !mounted) return;
        _wifiWatch?.cancel();
        final nav = Navigator.of(context, rootNavigator: true);
        nav.popUntil((r) => r.isFirst);
        _app.tab = 0;
        if (nav.context.mounted) {
          showDialog<void>(
            context: nav.context,
            builder: (c) => AlertDialog(
              icon: const Icon(Icons.wifi_off_rounded),
              title: const Text('Wi\u2011Fi was turned off'),
              content: const Text('Receiving stopped because Wi\u2011Fi was turned off. Turn Wi\u2011Fi on and tap Receive again.'),
              actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
            ),
          );
        }
      });
    }
  }

  /// Receive pressed: check the network, then open Wi-Fi Direct (or a hotspot if Wi-Fi Direct is unavailable).
  /// If the device is already on a Wi-Fi network, only Wi-Fi Direct is tried (no hotspot), so the existing
  /// Wi-Fi connection is not dropped.
  Future<void> _startReceivingAndHost() async {
    await _app.connection.startReceiving();
    if (!mounted) return;
    final l = _app.direct;
    if (!l.supported || l.active || l.busy) return; // already hosting / joined / working
    await l.startHosting(wifiDirect: true, hotspotFallback: !_app.connection.hasNetwork);
  }

  /// Android: if the system stops our hotspot / Wi-Fi Direct group, start it again quietly (no error screen).
  void _onLink() {
    final l = _app.direct;
    if (!Platform.isAndroid || !l.lostHost || l.state != LinkState.idle || l.busy) return;
    l.lostHost = false; // no automatic restart: the person starts a new one from the Direct connection screen
  }

  @override
  void dispose() {
    _app.direct.removeListener(_onLink);
    _wifiWatch?.cancel();
    _app.connection.endRole();
    _c.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Windows fallback: turn on Mobile hotspot in Windows settings, enter the name/password shown there.
  Future<void> _manualHotspot(BuildContext context, AppState a) async {
    await openLinkFix('hotspot');
    if (!context.mounted) return;
    final n = TextEditingController(), k = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Windows Mobile hotspot'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Turn on Mobile hotspot in the Windows settings window, then enter the network name and password shown there.'),
          const SizedBox(height: 12),
          TextField(controller: n, decoration: const InputDecoration(labelText: 'Network name', isDense: true)),
          const SizedBox(height: 8),
          TextField(controller: k, decoration: const InputDecoration(labelText: 'Password', isDense: true)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Show QR code')),
        ],
      ),
    );
    if (ok == true) a.direct.useManualHotspot(n.text, k.text);
  }

  /// "Other ways to connect": with several options they sit inside an expandable card;
  /// with only one (e.g. Windows: just the hotspot) the button is shown directly, no extra tap.
  Widget _connectOptions(BuildContext context, AppState a) {
    final options = <Widget>[
      if (Platform.isAndroid)
        OutlinedButton.icon(
          onPressed: () => Navigator.push(context, InstantRoute(builder: (_) => const ConnectToPcScreen())),
          icon: const Icon(Icons.computer_rounded),
          label: const Text('Connect to PC'),
        ),
      if (a.direct.supported)
        DirectConnectButton(
          onPressed: () => Navigator.push(context, InstantRoute(builder: (_) => const DirectConnectScreen())),
        ),
    ];
    if (options.isEmpty) return const SizedBox.shrink();
    if (options.length == 1) {
      return Align(alignment: Platform.isWindows ? Alignment.center : Alignment.centerLeft, child: options.first);
    }
    return Card(
      child: ExpansionTile(
        leading: const Icon(Icons.more_horiz_rounded),
        title: const Text('Other ways to connect'),
        onExpansionChanged: _scrollToBottom,
        childrenPadding: const EdgeInsets.fromLTRB(16, 5, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < options.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            SizedBox(width: double.infinity, child: options[i]), // same width for every button
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final m = a.connection;
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final checked = m.receiveReady; // QR codes only appear once the network check has finished
    final ip = m.hasNetwork && checked ? m.lanIp : null; // mobile data / odd interfaces don't count as a network
    final code = ip == null ? null : '$ip:${TransferService.port}';
    final qr = ip == null ? null : 'zapshare://connect?ip=$ip&port=${TransferService.port}&name=${Uri.encodeComponent(a.deviceName)}&id=${a.deviceId}';
    final hosting = a.direct.isHost && a.direct.ssid != null && (a.direct.state == LinkState.hosting || a.direct.state == LinkState.connected);
    final online = ip != null || hosting;
    return Scaffold(
      appBar: AppBar(title: const Text('Receive')),
      body: FileAccessGate(
        message: 'Allow file access so ZapShare can save the files you receive.',
        child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(controller: _scroll, padding: const EdgeInsets.all(20), children: [
            // While hosting a Wi-Fi Direct group / hotspot, always show its own status box (never hidden by ConnState).
            if (hosting) const HostLinkBox() else const DirectBanner(),
            Center(
              child: FadeTransition(
                opacity: Tween(begin: 0.5, end: 1.0).animate(_c),
                child: StatusPill(online ? 'Ready to receive' : m.state.label.isEmpty ? 'No network' : m.state.label, color: online ? Brand.success : cs.error, dot: true),
              ),
            ),
            const SizedBox(height: 16),
            // if (!checked)
            //   const SizedBox(height: 220, child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SizedBox(height: 12), Text('Checking network\u2026')])))
            if (hosting) ...[
              Center(child: Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), border: Border.all(color: cs.outlineVariant), boxShadow: [BoxShadow(color: Brand.blue.withOpacity(0.12), blurRadius: 28, offset: const Offset(0, 10))]), child: QrImageView(data: a.direct.payload, size: 220, backgroundColor: Colors.white))),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(a.direct.state == LinkState.connected ? Icons.check_circle_rounded : Icons.hourglass_top_rounded, color: a.direct.state == LinkState.connected ? Brand.success : cs.primary),
                      const SizedBox(width: 8),
                      Expanded(child: Text(a.direct.state == LinkState.connected ? 'Sender connected${a.direct.peerName == null ? '' : ': ${a.direct.peerName}'}' : '${a.direct.modeLabel[0].toUpperCase()}${a.direct.modeLabel.substring(1)} is on. Waiting for the sender to join…', style: t.titleSmall)),
                    ]),
                    const SizedBox(height: 10),
                    const Text('1. On the sender, open ZapShare and Tap Send.\n'
                      '2. Select the files, then Tap Continue.\n'
                      '3. Scan the QR code above. After connecting, the files will be transferred automatically.'),
                    const SizedBox(height: 10),
                    if (a.direct.note != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(a.direct.note!, style: t.bodySmall?.copyWith(color: cs.outline))),
                    SelectableText('Network: ${a.direct.ssid}', style: t.bodyMedium),
                    SelectableText('Password: ${a.direct.shownPass}', style: t.bodyMedium),
                    const SizedBox(height: 12),
                    if (a.direct.hasShortPass)
                      Text('(If you join from the phone\'s Wi\u2011Fi settings instead of the app, type ${a.direct.pass} as the password)', style: t.bodySmall?.copyWith(color: cs.outline)),
                    const SizedBox(height: 4),
                    Text('Scan failing? Join this network manually in Wi\u2011Fi settings (it appears as a normal Wi\u2011Fi network), then pick this device under Nearby devices.', style: t.bodySmall?.copyWith(color: cs.outline)),
                  ]),
                ),
              ),
            ] else if (qr != null)
              Center(child: Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24), border: Border.all(color: cs.outlineVariant), boxShadow: [BoxShadow(color: Brand.blue.withOpacity(0.12), blurRadius: 28, offset: const Offset(0, 10))]), child: QrImageView(data: qr, size: 220, backgroundColor: Colors.white))),
            // else if (a.direct.busy && a.direct.isHost)
            //   const SizedBox(height: 220, child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SizedBox(height: 12), Text('Creating connection\u2026')])))
            // (no "No Wi-Fi or hotspot connection" panel: the status pill above already says "No network")
            const SizedBox(height: 16),
            const SizedBox(height: 4),
            Center(child: Container(padding: const EdgeInsets.all(3), decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: cs.primary.withOpacity(0.5), width: 2)), child: const MyAvatar(radius: 28))),
            const SizedBox(height: 8),
            Center(child: Text(a.displayName.isEmpty ? a.deviceName : a.displayName, style: t.titleLarge)),
            Center(child: Text(a.deviceName, style: TextStyle(color: cs.onSurfaceVariant))),
            const SizedBox(height: 8),
            const Center(child: Text('Ask the sender to open ZapShare and pick this device.', textAlign: TextAlign.center)),
            if (checked && Platform.isWindows && !hosting && a.direct.error != null)
              Center(
                child: FilledButton.tonalIcon(
                  onPressed: () => _manualHotspot(context, a),
                  icon: const Icon(Icons.qr_code_2_rounded),
                  label: const Text('Use Windows hotspot manually'),
                ),
              ),
            // if (checked && !hosting && a.direct.supported && !a.direct.active && !a.direct.busy)
            //   Center(
            //     child: TextButton.icon(
            //       onPressed: a.direct.startHosting,
            //       icon: const Icon(Icons.wifi_tethering_rounded),
            //       label: const Text('Sender not on Wi\u2011Fi? Create a Wi\u2011Fi Direct group'),
            //     ),
            //   ),
            // if (m.fallbackSuggested) ...[
            //   const SizedBox(height: 16),
            //   Card(
            //     color: cs.secondaryContainer,
            //     child: Padding(
            //       padding: const EdgeInsets.all(14),
            //       child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            //         Text('Sender can\'t find you?', style: t.titleSmall),
            //         const SizedBox(height: 4),
            //         const Text('Create a temporary hotspot on this device. The sender joins it by scanning a QR code.'),
            //         const SizedBox(height: 10),
            //         FilledButton.icon(onPressed: a.direct.startHosting, icon: const Icon(Icons.wifi_tethering_rounded), label: const Text('Create hotspot')),
            //       ]),
            //     ),
            //   ),
            // ],
            const SizedBox(height: 12),
            _connectOptions(context, a),
          ]),
        ),
        ),
      ),
    );
  }
}
