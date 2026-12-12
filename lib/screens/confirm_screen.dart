import '../widgets/instant_route.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../core/utils.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../widgets/ui.dart';
import '../widgets/widgets.dart';
import 'devices_screen.dart';

/// Final review before choosing a device.
class ConfirmScreen extends StatelessWidget {
  const ConfirmScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final files = a.files;
    final total = files.fold<int>(0, (s, f) => s + f.size);
    final byCat = <FileCategory, int>{};
    for (final f in files) {
      byCat[f.category] = (byCat[f.category] ?? 0) + 1;
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Confirm files to send')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.all(20),
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: Brand.gradient,
                  borderRadius: BorderRadius.circular(Brand.radiusLg - 4),
                  boxShadow: [BoxShadow(color: Brand.blue.withOpacity(0.25), blurRadius: 22, offset: const Offset(0, 10))],
                ),
                child: Row(children: [
                  Container(
                    width: 56, height: 56,
                    decoration: BoxDecoration(color: Colors.white.withOpacity(0.2), borderRadius: BorderRadius.circular(18)),
                    child: const Icon(Icons.inventory_2_rounded, size: 28, color: Colors.white),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${files.length} file${files.length == 1 ? '' : 's'}  \u2022  ${fmtBytes(total)}',
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(color: Colors.white)),
                      const SizedBox(height: 6),
                      Wrap(spacing: 14, runSpacing: 4, children: [
                        for (final e in byCat.entries)
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(e.key.icon, size: 16, color: Colors.white.withOpacity(0.85)),
                            const SizedBox(width: 4),
                            Text('${e.value} ${e.key.label.toLowerCase()}', style: TextStyle(color: Colors.white.withOpacity(0.9))),
                          ]),
                      ]),
                    ]),
                  ),
                ]),
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: files.length,
                itemBuilder: (_, i) {
                  final f = files[i];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SoftCard(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      child: ListTile(
                    leading: FileThumb(name: f.name, path: f.path),
                    title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${p.extension(f.name).isEmpty ? 'file' : p.extension(f.name)}  \u2022  ${p.dirname(f.path)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(fmtBytes(f.size)),
                      IconButton(tooltip: 'Remove', icon: const Icon(Icons.close_rounded), onPressed: () {
                        a.removePaths({f.path});
                        if (a.files.isEmpty) Navigator.pop(context);
                      }),
                    ]),
                  ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(20),
              child: Row(children: [
                OutlinedButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back_rounded), label: const Text('Back to edit')),
                const Spacer(),
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size(260, 60), textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                  onPressed: files.isEmpty ? null : () => Navigator.push(context, InstantRoute(builder: (_) => const DevicesScreen())),
                  icon: const Icon(Icons.send_rounded),
                  label: const Text('Continue'),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
