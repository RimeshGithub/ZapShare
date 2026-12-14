import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../core/utils.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../widgets/widgets.dart';
import 'direct_screen.dart';

/// Opens by itself while files are being transferred (there is no Transfers tab any more).
/// While it is open this device is visible under "Nearby devices" on other devices (so "Send more" works both ways).
class TransferScreen extends StatefulWidget {
  const TransferScreen({super.key});
  @override
  State<TransferScreen> createState() => _TransferScreenState();
}

class _TransferScreenState extends State<TransferScreen> {
  late final AppState _app;

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    _app.setTransferScreenOpen(true);
  }

  @override
  void dispose() {
    _app.setTransferScreenOpen(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const _TransferBody();
}

class _TransferBody extends StatelessWidget {
  const _TransferBody();
  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final list = a.transfers; // finished items of earlier batches are dropped when a new batch starts (see AppState.onItem)
    return Scaffold(
      appBar: AppBar(
        title: const Text('Transfers'),
        actions: [
          if (a.direct.active && !a.direct.busy)
            TextButton.icon(onPressed: a.direct.disconnect, icon: const Icon(Icons.link_off_rounded), label: const Text('Disconnect')),
          // TextButton(onPressed: a.clearFinished, child: const Text('Clear finished')),
        ],
      ),
      // "Send more" is disabled while any transfer is still running (active / paused / waiting).
      floatingActionButton: ListenableBuilder(
        listenable: Listenable.merge(list),
        builder: (context, _) {
          final busy = list.any((t) => t.running);
          final cs = Theme.of(context).colorScheme;
          return FloatingActionButton.extended(
            onPressed: busy
                ? null
                : () {
                    Navigator.of(context).popUntil((r) => r.isFirst);
                    a.clearAll(); // start the new selection empty
                    a.tab = 1; // the Send screen
                  },
            tooltip: busy ? 'Wait for the current transfer to finish' : null,
            backgroundColor: busy ? cs.onSurface.withOpacity(0.12) : null,
            foregroundColor: busy ? cs.onSurface.withOpacity(0.38) : null,
            elevation: busy ? 0 : null,
            highlightElevation: busy ? 0 : null,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Send more'),
          );
        },
      ),
      body: SafeArea(
        child: Column(children: [
          const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 0), child: DirectBanner()),
          if (a.sendMoreError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: ListTile(
                  leading: const Icon(Icons.error_outline_rounded),
                  title: Text(a.sendMoreError!),
                  trailing: IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => a.dismissSendMoreError()),
                ),
              ),
            ),
          Expanded(
            child: list.isEmpty
                ? const EmptyState(Icons.swap_vert_rounded, 'No active transfers')
                : Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 800),
                      child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
                        ListenableBuilder(
                          listenable: Listenable.merge(list),
                          builder: (_, __) {
                            final total = list.fold<int>(0, (s, t) => s + t.size);
                            final done = list.fold<int>(0, (s, t) => s + t.transferred);
                            final speed = list.where((t) => t.status == TStatus.active).fold<double>(0, (s, t) => s + t.speed);
                            final left = total - done;
                            final p = total == 0 ? 0.0 : done / total;
                            return Container(
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                gradient: Brand.gradient,
                                borderRadius: BorderRadius.circular(Brand.radiusLg - 4),
                                boxShadow: [BoxShadow(color: Brand.blue.withOpacity(0.28), blurRadius: 24, offset: const Offset(0, 10))],
                              ),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Row(children: [
                                  Text('Overall progress', style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Colors.white.withOpacity(0.85))),
                                  const Spacer(),
                                  Text('${(p * 100).toStringAsFixed(0)}%', style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: Colors.white)),
                                ]),
                                const SizedBox(height: 12),
                                TweenAnimationBuilder<double>(
                                  tween: Tween(begin: 0, end: p.clamp(0.0, 1.0).toDouble()),
                                  duration: const Duration(milliseconds: 350),
                                  curve: Curves.easeOutCubic,
                                  builder: (_, v, __) => ClipRRect(
                                    borderRadius: BorderRadius.circular(99),
                                    child: LinearProgressIndicator(value: v, minHeight: 8, color: Colors.white, backgroundColor: Colors.white.withOpacity(0.25)),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text('${fmtBytes(done)} of ${fmtBytes(total)}  \u2022  ${fmtSpeed(speed)}  \u2022  ${fmtDur(speed > 1 ? Duration(seconds: (left / speed).ceil()) : null)} left',
                                    style: TextStyle(color: Colors.white.withOpacity(0.9))),
                              ]),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        for (final t in list) TransferCard(key: ValueKey('${t.session}-${t.id}'), item: t, app: a),
                      ]),
                    ),
                  ),
          ),
        ]),
      ),
    );
  }
}
