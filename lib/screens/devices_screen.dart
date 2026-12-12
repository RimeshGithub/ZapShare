import '../widgets/instant_route.dart';
import 'dart:async';
import 'dart:io';
import 'package:app_settings/app_settings.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../services/connection_manager.dart';
import '../services/direct_link.dart';
import '../core/theme.dart';
import '../state/app_state.dart';
import '../widgets/profile_widgets.dart';
import '../widgets/ui.dart';
import '../widgets/direct_connect_button.dart';
import 'connect_pc_screen.dart';
import 'direct_screen.dart';

class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key});
  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 3))..repeat();
  final _ip = TextEditingController();
  final _scroll = ScrollController();

  /// After "Other ways to connect" opens, scroll down so everything inside it is visible.
  void _scrollToBottom(bool open) {
    if (!open) return;
    Future.delayed(const Duration(milliseconds: 250), () {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    });
  }
  late final AppState _app;
  bool busy = false;
  String? _err; // inline (non-modal) message

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    // check network + search; hotspot fallback if nothing shows up (after the first frame: it notifies listeners)
    WidgetsBinding.instance.addPostFrameCallback((_) => _app.connection.startSending());
  }

  @override
  void dispose() {
    _app.connection.endRole();
    _c.dispose();
    _ip.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _connect(Peer peer) async {
    final a = context.read<AppState>();
    if (busy) return; // prevent duplicate connection attempts
    setState(() {
      busy = true;
      _err = null;
    });
    try {
      await a.sendTo(peer);
      if (!mounted) return;
      // the transfers screen opens by itself (and closes this one)
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        _err = '${e.toString().replaceFirst('Exception: ', '')}\nKeep ZapShare open on the other device and make sure both are on the same network, or scan its QR code.';
      });
    }
  }

  Future<void> _scan() async {
    final uri = await Navigator.push<Uri>(context, InstantRoute(builder: (_) => const QrScanScreen()));
    if (uri == null || !mounted) return;
    if (uri.host == 'hotspot') {
      Navigator.push(context, InstantRoute(builder: (_) => DirectConnectScreen(joinUri: uri)));
      return;
    }
    if (!_app.connection.hasNetwork) {
      // A normal connection code needs a shared network: ask for Wi-Fi (Android) and carry on once it is connected.
      if (Platform.isAndroid) {
        await _app.direct.ensureWifiOn(force: true);
        for (var i = 0; i < 15 && mounted && !_app.connection.hasNetwork; i++) {
          await Future.delayed(const Duration(seconds: 1));
        }
      }
      if (!mounted) return;
      if (!_app.connection.hasNetwork) {
        setState(() => _err = 'Not connected to Wi‑Fi. Connect to the same network as the receiver, or scan the code the receiver shows after it creates a hotspot.');
        return;
      }
    }
    _connect(Peer(
      id: uri.queryParameters['id'] ?? 'qr',
      name: uri.queryParameters['name'] ?? uri.queryParameters['ip']!,
      ip: uri.queryParameters['ip']!,
      kind: DeviceKind.phone,
      port: int.tryParse(uri.queryParameters['port'] ?? '') ?? 45455,
    ));
  }


  /// "Other ways to connect": with several options they sit inside an expandable card;
  /// with only one (e.g. Windows: just the hotspot) the button is shown directly, no extra tap.
  Widget _connectOptions(BuildContext context, AppState a) {
    final hotspot = DirectConnectButton(
      onPressed: () => Navigator.push(context, InstantRoute(builder: (_) => const DirectConnectScreen())),
    );
    final connectPc = OutlinedButton.icon(
      onPressed: () => Navigator.push(context, InstantRoute(builder: (_) => const ConnectToPcScreen())),
      icon: const Icon(Icons.computer_rounded),
      label: const Text('Connect to PC'),
    );
    final options = <Widget>[
      // if (Platform.isAndroid) connectPc,
      if (a.direct.supported) hotspot,
    ];
    if (options.isEmpty) return const SizedBox.shrink();
    if (options.length == 1) {
      return Padding(padding: const EdgeInsets.only(top: 4), child: Align(alignment: Platform.isWindows ? Alignment.center : Alignment.centerLeft, child: options.first));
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
    final peers = a.discovery.receivers; // only devices that are on their Receive screen
    return Scaffold(
      appBar: AppBar(title: const Text('Nearby devices'), actions: [
        IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh_rounded), onPressed: a.discovery.refresh),
        const SizedBox(width: 15),
      ]),
      body: AbsorbPointer(
        absorbing: busy,
        child: ListView(controller: _scroll, padding: const EdgeInsets.all(16), children: [
          const DirectBanner(),
          if (_err != null)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: ListTile(
                leading: const Icon(Icons.error_outline_rounded),
                title: Text(_err!),
                trailing: IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _err = null)),
              ),
            ),
          SizedBox(
            height: 200,
            child: AnimatedBuilder(
              animation: _c,
              builder: (_, __) => Stack(alignment: Alignment.center, children: [
                for (var i = 0; i < 3; i++)
                  Builder(builder: (_) {
                    final v = (_c.value + i / 3) % 1;
                    return Container(
                      width: 70 + 130 * v, height: 70 + 130 * v,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: cs.primary.withOpacity(0.07 * (1 - v)),
                        border: Border.all(color: cs.primary.withOpacity(0.8 * (1 - v)), width: 1.6),
                      ),
                    );
                  }),
                Container(
                  width: 68, height: 68,
                  decoration: BoxDecoration(
                    gradient: Brand.gradient,
                    shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: cs.primary.withOpacity(0.4), blurRadius: 20, offset: const Offset(0, 6))],
                  ),
                  child: Icon(busy ? Icons.sync_rounded : Icons.radar_rounded, color: Colors.white, size: 32),
                ),
              ]),
            ),
          ),
          Center(child: Text(busy ? 'Waiting for the other device to accept…' : peers.isEmpty ? m.state.label.isEmpty ? 'Searching for devices…' : m.state.label : '${peers.length} device(s) found', style: Theme.of(context).textTheme.titleMedium)),
          Center(child: Padding(padding: const EdgeInsets.only(top: 4), child: Text(m.networkText, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)))),
          if (Platform.isAndroid && peers.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FilledButton.tonalIcon(
                onPressed: _scan,
                icon: const Icon(Icons.qr_code_scanner_rounded),
                label: const Text('Scan receiver\'s QR code'),
              ),
            ),
          const SizedBox(height: 12),
          for (final p in peers)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: SoftCard(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(children: [
                  p.avatarPath != null
                      ? ProfileAvatar(name: p.name, seed: p.id, path: p.avatarPath, radius: 24)
                      : IconBadge(p.kind == DeviceKind.desktop ? Icons.computer_rounded : Icons.smartphone_rounded, size: 48),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 4),
                      Row(children: [
                        Container(width: 8, height: 8, decoration: const BoxDecoration(color: Brand.success, shape: BoxShape.circle)),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(p.device != null && p.device != p.name ? '${p.device}  •  Available' : 'Available',
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                        ),
                      ]),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 18)),
                    onPressed: () => _connect(p),
                    child: const Text('Send'),
                  ),
                ]),
              ),
            ),
          const SizedBox(height: 4),
          _connectOptions(context, a),
        ]),
      ),
    );
  }
}

class QrScanScreen extends StatefulWidget {
  const QrScanScreen();
  @override
  State<QrScanScreen> createState() => QrScanScreenState();
}

class QrScanScreenState extends State<QrScanScreen> {
  bool done = false;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Scan ZapShare QR')),
        body: Stack(fit: StackFit.expand, children: [
          MobileScanner(onDetect: (cap) {
          final raw = cap.barcodes.isEmpty ? null : cap.barcodes.first.rawValue;
          if (done || raw == null) return;
          if (raw.startsWith('zapshare://')) {
            done = true;
            Navigator.pop(context, Uri.parse(raw));
          } else if (raw.toUpperCase().startsWith('WIFI:')) {
            // Standard Wi-Fi QR: treat it as a hotspot code.
            final q = DirectLink.parseQr(raw);
            if (q == null) return;
            done = true;
            Navigator.pop(context, Uri(scheme: 'zapshare', host: 'hotspot', queryParameters: q));
          }
          }),
          // Square viewfinder: dimmed surroundings + corner brackets.
          const IgnorePointer(child: CustomPaint(painter: _ScanBoxPainter())),
          const Positioned(
            left: 0, right: 0, bottom: 48,
            child: Text('Align the QR code inside the square',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 14)),
          ),
        ]),
      );
}

class _ScanBoxPainter extends CustomPainter {
  const _ScanBoxPainter();
  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide * 0.7;
    final box = RRect.fromRectAndRadius(
        Rect.fromCenter(center: size.center(Offset.zero), width: side, height: side), const Radius.circular(16));
    // Dim everything outside the square.
    final dim = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(box)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(dim, Paint()..color = Colors.black54);
    // Corner brackets.
    final p = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    final r = box.outerRect, c = 28.0;
    for (final sx in [-1, 1]) {
      for (final sy in [-1, 1]) {
        final x = sx < 0 ? r.left : r.right, y = sy < 0 ? r.top : r.bottom;
        canvas.drawLine(Offset(x, y), Offset(x - sx * c, y), p);
        canvas.drawLine(Offset(x, y), Offset(x, y - sy * c), p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}
