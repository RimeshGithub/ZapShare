import '../widgets/instant_route.dart';
import 'dart:io';
import 'package:app_settings/app_settings.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../services/connection_manager.dart';
import '../services/direct_link.dart';
import '../core/theme.dart';
import '../state/app_state.dart';
import '../widgets/ui.dart';
import 'devices_screen.dart';

/// Opens the OS settings page that fixes a problem reported by [DirectLink.fix].
Future<void> openLinkFix(String fix) async {
  if (Platform.isAndroid) {
    final type = switch (fix) {
      'location' => AppSettingsType.location,
      'wifi' => AppSettingsType.wifi,
      'hotspot' => AppSettingsType.hotspot,
      _ => AppSettingsType.settings,
    };
    await AppSettings.openAppSettings(type: type);
  } else if (Platform.isWindows) {
    final uri = fix == 'wifi' ? 'ms-settings:network-wifi' : 'ms-settings:network-mobilehotspot';
    await Process.run('cmd', ['/c', 'start', '', uri]);
  }
}

String fixLabel(String fix) => switch (fix) {
      'app' => 'App permissions',
      'location' => 'Location settings',
      'wifi' => 'Wi‑Fi settings',
      _ => 'Hotspot settings',
    };

/// Connection status card (Searching / Creating hotspot / Waiting / Connecting / Connected / Transferring / ...).
class DirectBanner extends StatelessWidget {
  const DirectBanner({super.key});
  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final m = a.connection;
    final l = a.direct;
    final st = m.state;
    // Only failures are shown (they carry the fix buttons); progress states like "Waiting for device…" are hidden.
    if (st != ConnState.failed) return const SizedBox.shrink();
    // Plain same-network connection: no "Connected to <device>" banner (the device list already shows who is there).
    if (st == ConnState.connected && !l.active) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final failed = st == ConnState.failed;
    final ok = st == ConnState.connected || st == ConnState.transferring;
    final detail = st == ConnState.connected ? '' : m.detail; // never show "Connected to <name>"
    final accent = failed ? cs.error : ok ? Brand.success : cs.primary;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accent.withOpacity(0.08),
        borderRadius: BorderRadius.circular(Brand.radius),
        border: Border.all(color: accent.withOpacity(0.28)),
      ),
      child: Row(children: [
        IconBadge(failed ? Icons.error_outline_rounded : ok ? Icons.check_circle_rounded : Icons.wifi_tethering_rounded, color: accent, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(st.label, style: Theme.of(context).textTheme.titleSmall),
            if (detail.isNotEmpty) Text(detail, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
        if (st.busy)
          const Padding(padding: EdgeInsets.only(left: 8), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
        else if (failed && l.fix != null)
          TextButton(onPressed: () => openLinkFix(l.fix!), child: Text(fixLabel(l.fix!))),
      ]),
    );
  }
}

/// Receiver-side box that is ALWAYS visible while this device hosts a Wi-Fi Direct group or hotspot.
/// It reads the link itself, so it does not depend on ConnState (which hides DirectBanner when idle,
/// when "connected" without a link, or when the state flips during discovery / transfers).
class HostLinkBox extends StatelessWidget {
  const HostLinkBox({super.key});
  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final l = a.direct;
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final sending = a.connection.state == ConnState.transferring;
    final connected = l.state == LinkState.connected;
    final accent = (sending || connected) ? Brand.success : cs.primary;
    final isP2p = l.mode == LinkMode.wifiDirect;
    final kind = isP2p ? 'Wi‑Fi Direct' : 'Hotspot';
    final title = sending
        ? 'Transferring'
        : connected
            ? 'Sender connected${l.peerName == null ? '' : ': ${l.peerName}'}'
            : 'Waiting for device…';
    final sub = '${connected || sending ? '' : 'Waiting for the other device to join…'}';
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accent.withOpacity(0.08),
        borderRadius: BorderRadius.circular(Brand.radius),
        border: Border.all(color: accent.withOpacity(0.28)),
      ),
      child: Row(children: [
        IconBadge(isP2p ? Icons.wifi_tethering_rounded : Icons.settings_input_antenna_rounded, color: accent, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: t.titleSmall),
            if (!connected && !sending) Text(sub, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            // Why Wi-Fi Direct was not used (e.g. "no Wi-Fi Direct" / "chip busy"), so the fallback is explained here.
            if (l.note != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(l.note!, style: t.bodySmall?.copyWith(color: cs.outline))),
          ]),
        ),
        if (!connected && !sending)
          const Padding(padding: EdgeInsets.only(left: 8), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
      ]),
    );
  }
}

class DirectConnectScreen extends StatefulWidget {
  final bool autoStart;
  final Uri? joinUri; // zapshare://hotspot?ssid=..&pass=.. (from a scanned QR)
  const DirectConnectScreen({super.key, this.autoStart = false, this.joinUri});
  @override
  State<DirectConnectScreen> createState() => _DirectConnectScreenState();
}

class _DirectConnectScreenState extends State<DirectConnectScreen> {
  final _ssid = TextEditingController(), _pass = TextEditingController();

  @override
  void initState() {
    super.initState();
    final u = widget.joinUri;
    if (u != null) {
      _ssid.text = u.queryParameters['ssid'] ?? '';
      _pass.text = u.queryParameters['pass'] ?? '';
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final l = context.read<AppState>().direct;
      if (l.active || l.busy) return;
      if (u != null && _ssid.text.isNotEmpty) _joinFrom(u.queryParameters);
    });
  }

  @override
  void dispose() {
    _ssid.dispose();
    _pass.dispose();
    super.dispose();
  }

  /// Joins using everything the QR code carried (security type, receiver address/port/name).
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
    if (uri == null || !mounted) return;
    if (uri.host != 'hotspot') return; // not a hotspot code: ignore quietly
    _ssid.text = uri.queryParameters['ssid'] ?? '';
    _pass.text = uri.queryParameters['pass'] ?? '';
    if (_ssid.text.isNotEmpty) _joinFrom(uri.queryParameters);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final l = app.direct;
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final showQr = l.isHost && (l.state == LinkState.hosting || l.state == LinkState.connected) && l.ssid != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Connection'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            const Text('Use this when both devices are not on the same Wi‑Fi. One device creates a temporary hotspot and the other joins it. '
                'No internet or mobile data is needed.'),
            const SizedBox(height: 12),
            const DirectBanner(),
            if (l.fix != null && l.state == LinkState.idle)
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(onPressed: () => openLinkFix(l.fix!), child: Text('Open ${fixLabel(l.fix!)}')),
              ),
            if (showQr)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: cs.outlineVariant)),
                      child: QrImageView(data: l.payload, size: 220, backgroundColor: Colors.white),
                    ),
                    const SizedBox(height: 12),
                    const Text('On the other device, Scan this QR code.', textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    SelectableText('Network: ${l.ssid}', style: t.titleSmall),
                    SelectableText('Password: ${l.shownPass}', style: t.titleSmall),
                    // if (l.hasShortPass)
                    //   Text('(In system Wi\u2011Fi settings type ${l.pass}.)', style: t.bodySmall?.copyWith(color: cs.outline)),
                  ]),
                ),
              ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Create a Wi‑Fi Direct group or Hotspot',
                      style: t.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      Platform.isAndroid
                          ? 'If the receiver cannot create one, create it on the sender instead.'
                          : 'Windows will start its Mobile Hotspot. If it cannot, open the hotspot settings and turn it on manually.',
                    ),
                    const SizedBox(height: 10),

                    LayoutBuilder(
                      builder: (context, c) {
                        const buttonHeight = 56.0;

                        Widget lbl(String s) => Text(
                              s,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            );

                        final buttons = <Widget>[
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              fixedSize: const Size.fromHeight(buttonHeight),
                            ),
                            onPressed: l.active || l.busy
                                ? null
                                : () => l.startHosting(wifiDirect: true),
                            icon: const Icon(Icons.wifi_tethering_rounded),
                            label: lbl('Create Wi‑Fi Direct group'),
                          ),

                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              fixedSize: const Size.fromHeight(buttonHeight),
                            ),
                            onPressed: l.active || l.busy
                                ? null
                                : () => l.startHosting(wifiDirect: false),
                            icon: const Icon(Icons.wifi_rounded),
                            label: lbl('Create Hotspot'),
                          ),

                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              fixedSize: const Size.fromHeight(buttonHeight),
                            ),
                            onPressed: l.active && !l.busy ? l.disconnect : null,
                            icon: const Icon(Icons.link_off_rounded),
                            label: lbl('Disconnect'),
                          ),
                        ];

                        if (c.maxWidth >= 520) {
                          // Wide screens: equal width and equal height.
                          return Row(
                            children: [
                              for (var i = 0; i < buttons.length; i++) ...[
                                if (i > 0) const SizedBox(width: 8),
                                Expanded(child: buttons[i]),
                              ],
                            ],
                          );
                        }

                        // Narrow screens: full width and equal height.
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < buttons.length; i++) ...[
                              if (i > 0) const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: buttons[i],
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Join a hotspot (on the other device)', style: t.titleSmall),
                  const SizedBox(height: 4),
                  if (!Platform.isAndroid)
                    const Text(
                      "Type the network name and password shown on the other device.",
                    ),
                  const SizedBox(height: 10),
                  if (Platform.isAndroid)
                    OutlinedButton.icon(onPressed: l.active || l.busy ? null : _scan, icon: const Icon(Icons.qr_code_scanner_rounded), label: const Text('Scan QR code')),
                  const SizedBox(height: 10),
                  TextField(controller: _ssid, decoration: const InputDecoration(labelText: 'Network name', isDense: true)),
                  const SizedBox(height: 8),
                  TextField(controller: _pass, decoration: const InputDecoration(labelText: 'Password', isDense: true)),
                  const SizedBox(height: 10),
                  FilledButton.tonal(
                    onPressed: l.active || l.busy ? null : () => l.join(_ssid.text, _pass.text),
                    child: const Text('Join'),
                  ),
                ]),
              ),
            ),
            const SizedBox(height: 8),
            Text('Once connected, the other device appears automatically under Nearby devices.',
                style: t.bodySmall?.copyWith(color: cs.outline)),
          ]),
        ),
      ),
    );
  }
}
