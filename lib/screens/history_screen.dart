import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../core/theme.dart';
import '../core/utils.dart';
import '../state/app_state.dart';
import '../widgets/ui.dart';
import '../widgets/widgets.dart';

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Column(children: [
      ScreenHeader(
        'History',
        subtitle: a.history.isEmpty ? null : '${a.history.length} transfer${a.history.length == 1 ? '' : 's'}',
        actions: [
          if (a.history.isNotEmpty)
            TextButton.icon(onPressed: a.clearHistory, icon: const Icon(Icons.delete_outline_rounded, size: 20), label: const Text('Clear')),
        ],
      ),
      Expanded(
        child: a.history.isEmpty
            ? const EmptyState(Icons.history_rounded, 'No transfers yet')
                  : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                    itemCount: a.history.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final h = a.history[i];
                      final ok = h.status == 'done';
                      final canOpen = ok && !h.outgoing && File(h.path).existsSync();
                      final status = ok ? 'Completed' : '${h.status[0].toUpperCase()}${h.status.substring(1)}';
                      return SoftCard(
                        padding: const EdgeInsets.all(14),
                        child: Row(children: [
                          FileThumb(name: h.name, path: canOpen ? h.path : '', size: 48),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(h.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall),
                              const SizedBox(height: 3),
                              Row(children: [
                                Icon(h.outgoing ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: 13, color: cs.onSurfaceVariant),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text('${h.outgoing ? 'To' : 'From'} ${h.peer}', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                                ),
                              ]),
                              const SizedBox(height: 2),
                              Text('${DateFormat('MMM d, yyyy HH:mm').format(h.time)}  \u2022  ${fmtBytes(h.size)}', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                              const SizedBox(height: 8),
                              StatusPill(status, color: ok ? Brand.success : cs.error, icon: ok ? Icons.check_rounded : Icons.error_outline_rounded),
                            ]),
                          ),
                          if (canOpen)
                            Column(mainAxisSize: MainAxisSize.min, children: [
                              IconButton(tooltip: 'Open', icon: const Icon(Icons.open_in_new_rounded), onPressed: () => OpenFilex.open(h.path)),
                              IconButton(tooltip: 'Share', icon: const Icon(Icons.share_rounded), onPressed: () => Share.shareXFiles([XFile(h.path)])),
                            ]),
                        ]),
                      );
                    },
                  ),
      ),
    ]);
  }
}
