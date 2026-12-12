import '../widgets/instant_route.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/direct_link.dart';
import '../state/app_state.dart';
import 'devices_screen.dart';
import 'direct_screen.dart';

/// Android receiver: leave this phone's own hotspot and join the PC's hotspot instead
/// (scan the PC's QR code, or type its network name and password).
class ConnectToPcScreen extends StatefulWidget {
  const ConnectToPcScreen({super.key});
  @override
  State<ConnectToPcScreen> createState() => _ConnectToPcScreenState();
}

class _ConnectToPcScreenState extends State<ConnectToPcScreen> {
  final _ssid = TextEditingController(), _pass = TextEditingController();
  bool _releasing = true;

  @override
  void initState() {
    super.initState();
    final l = context.read<AppState>().direct;
    l.addListener(_watch);
    // Close this phone's own hotspot / Wi-Fi Direct group first.
    Future(() async {
      if (l.active) await l.disconnect();
      if (mounted) setState(() => _releasing = false);
    });
  }

  @override
  void dispose() {
    context.read<AppState>().direct.removeListener(_watch);
    _ssid.dispose();
    _pass.dispose();
    super.dispose();
  }

  /// Joined the PC's network: go back to the Receive screen.
  void _watch() {
    final l = context.read<AppState>().direct;
    if (!_releasing && !l.isHost && (l.state == LinkState.joined || l.state == LinkState.connected) && mounted) {
      l.removeListener(_watch);
      Navigator.of(context).pop();
    }
  }

  void _joinFrom(Map<String, String> q) {
    context.read<AppState>().direct.join(
          q['ssid'] ?? _ssid.text,
          q['pass'] ?? _pass.text,
          sec: q['sec'] ?? 'WPA2',
          ip: q['ip'],
          port: int.tryParse(q['port'] ?? ''),
          peerId: q['id'],
          peerName: q['name'],
          linkMode: q['mode'],
        );
  }

  Future<void> _scan() async {
    final uri = await Navigator.push<Uri>(context, InstantRoute(builder: (_) => const QrScanScreen()));
    if (uri == null || !mounted || uri.host != 'hotspot') return;
    _ssid.text = uri.queryParameters['ssid'] ?? '';
    _pass.text = uri.queryParameters['pass'] ?? '';
    if (_ssid.text.isNotEmpty) _joinFrom(uri.queryParameters);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.watch<AppState>().direct;
    final busy = _releasing || l.busy;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Connect to PC')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            const Text('This phone\'s hotspot has been turned off.'),
            const SizedBox(height: 8),
            const Text('On the PC: open ZapShare, select the files, then click "Direct connection using Wi‑Fi Direct or Hotspot" and create the hotspot. '
                'Then scan the QR code shown on the PC, or type its network name and password below.'),
            const SizedBox(height: 12),
            const DirectBanner(),
            if (_releasing) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Join the PC\'s network', style: t.titleSmall),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(onPressed: busy ? null : _scan, icon: const Icon(Icons.qr_code_scanner_rounded), label: const Text('Scan QR code')),
                  const SizedBox(height: 12),
                  TextField(controller: _ssid, decoration: const InputDecoration(labelText: 'Network name', isDense: true)),
                  const SizedBox(height: 8),
                  TextField(controller: _pass, decoration: const InputDecoration(labelText: 'Password', isDense: true)),
                  const SizedBox(height: 10),
                  FilledButton.tonal(
                    onPressed: busy ? null : () => l.join(_ssid.text, _pass.text),
                    child: const Text('Join'),
                  ),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
