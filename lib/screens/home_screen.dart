import '../widgets/instant_route.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../core/utils.dart';
import '../core/wifi_gate.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../widgets/anim.dart';
import '../widgets/profile_widgets.dart';
import '../widgets/ui.dart';
import '../widgets/widgets.dart';
import 'receive_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  String _greeting() {
    final h = DateTime.now().hour;
    return h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final name = a.displayName.isEmpty ? 'there' : a.displayName;

    // Big Send / Receive tiles: white in light theme, black in dark theme.
    final isDark = Theme.of(context).brightness == Brightness.dark;
    Widget action({required IconData icon, required String label, required String caption, required VoidCallback onTap}) {
      return Expanded(
        child: Pressable(
          child: Material(
            color: isDark ? Colors.black : Colors.white,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Brand.radiusLg - 4),
              side: BorderSide(color: cs.outlineVariant),
            ),
            child: InkWell(
              onTap: onTap,
              child: SizedBox(
                height: 150,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(
                      width: 46, height: 46,
                      decoration: BoxDecoration(color: cs.primary.withOpacity(0.12), borderRadius: BorderRadius.circular(15)),
                      child: Icon(icon, color: cs.primary, size: 26),
                    ),
                    const Spacer(),
                    Text(label, style: t.titleLarge?.copyWith(color: cs.onSurface, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(caption, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
    }

    // Quick-access pill.
    Widget quick(FileCategory? c, IconData i, String l, Color col) => Pressable(
          child: Material(
            color: cs.surfaceContainer,
            clipBehavior: Clip.antiAlias,
            shape: StadiumBorder(side: BorderSide(color: cs.outlineVariant)),
            child: InkWell(
              onTap: () {
                a.tab = 1;
                if (!Platform.isAndroid) a.pickFiles(c);
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 18, 10),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    width: 30, height: 30,
                    decoration: BoxDecoration(color: col.withOpacity(0.14), shape: BoxShape.circle),
                    child: Icon(i, color: col, size: 17),
                  ),
                  const SizedBox(width: 10),
                  Text(l, style: t.labelLarge),
                ]),
              ),
            ),
          ),
        );

    final recent = a.history.take(5).toList();

        return ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 28), children: [
          // Top bar (on Windows the logo and name live in the nav rail; only the profile stays here, top right)
          FadeSlideIn(
            child: Row(children: [
              if (!Platform.isWindows) ...[
                const BrandMark(size: 40),
                const SizedBox(width: 12),
                Text('ZapShare', style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800, fontSize: 22)),
              ],
              const Spacer(),
              Tooltip(
                message: 'Profile & Settings',
                child: Pressable(
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => a.tab = 4,
                    child: Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: cs.primary.withOpacity(0.5), width: 2)),
                      child: const MyAvatar(radius: 19),
                    ),
                  ),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 20),


          // Hero
          FadeSlideIn(
            delay: const Duration(milliseconds: 80),
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF3B82F6), Color(0xFF1D4ED8), Color(0xFF172554)],
                  stops: [0, 0.6, 1],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(Brand.radiusLg),
              ),
              child: Stack(children: [
                Positioned(
                  right: -50, top: -50,
                  child: Container(width: 190, height: 190, decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withOpacity(0.08))),
                ),
                Positioned(
                  right: 40, bottom: -70,
                  child: Container(width: 150, height: 150, decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withOpacity(0.06))),
                ),
                Positioned(
                  right: 22, top: 22,
                  child: Icon(Icons.bolt_rounded, size: 64, color: Colors.white.withOpacity(0.28)),
                ),
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${_greeting()},', style: t.titleMedium?.copyWith(color: Colors.white.withOpacity(0.8), fontWeight: FontWeight.w500)),
                    Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.headlineMedium?.copyWith(color: Colors.white)),
                    const SizedBox(height: 6),
                    Text('What would you like to share today?', style: TextStyle(color: Colors.white.withOpacity(0.85), fontSize: 15)),
                  ]),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 16),

          // Send / Receive
          FadeSlideIn(
            delay: const Duration(milliseconds: 160),
            child: Row(children: [
              action(icon: Icons.arrow_upward_rounded, label: 'Send', caption: 'Pick files to share', onTap: () => a.tab = 1),
              const SizedBox(width: 12),
              action(
                icon: Icons.arrow_downward_rounded,
                label: 'Receive',
                caption: 'Get files nearby',
                onTap: () async {
                  if (!await ensureWifiOrAsk(context, 'receive files')) return;
                  if (!context.mounted) return;
                  Navigator.push(context, InstantRoute(builder: (_) => const ReceiveScreen()));
                },
              ),
            ]),
          ),
          const SizedBox(height: 28),

          // Quick access
          FadeSlideIn(delay: const Duration(milliseconds: 240), child: const SectionLabel('Quick access')),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(children: [
              for (final e in <(FileCategory?, IconData, String)>[
                (FileCategory.image, Icons.image_rounded, 'Photos'),
                (FileCategory.video, Icons.movie_rounded, 'Videos'),
                (FileCategory.audio, Icons.music_note_rounded, 'Music'),
                (FileCategory.apk, Icons.android_rounded, 'Apps'),
                (null, Icons.folder_rounded, 'Files'),
              ].indexed)
                FadeSlideIn(
                  delay: Duration(milliseconds: 300 + e.$1 * 70),
                  dy: 14,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: quick(e.$2.$1, e.$2.$2, e.$2.$3, (e.$2.$1 ?? FileCategory.other).color),
                  ),
                ),
            ]),
          ),

          // Recent activity
          if (recent.isNotEmpty) ...[
            const SizedBox(height: 28),
            FadeSlideIn(
              delay: const Duration(milliseconds: 420),
              dy: 14,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SectionLabel('Recent activity', trailing: TextButton(onPressed: () => a.tab = 5, child: const Text('See all'))),
                SoftCard(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(children: [
                    for (var i = 0; i < recent.length; i++) ...[
                      if (i > 0) Divider(height: 1, indent: 72, color: cs.outlineVariant),
                      _RecentTile(entry: recent[i]),
                    ],
                  ]),
                ),
              ]),
            ),
          ],
        ]);
  }
}

class _RecentTile extends StatelessWidget {
  final HistoryEntry entry;
  const _RecentTile({required this.entry});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final ok = entry.status == 'done';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(children: [
        FileThumb(name: entry.name, path: !entry.outgoing && ok ? entry.path : '', size: 44),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall),
            const SizedBox(height: 2),
            Text('${entry.outgoing ? 'Sent to' : 'Received from'} ${entry.peer}  \u2022  ${fmtBytes(entry.size)}  \u2022  ${DateFormat('MMM d').format(entry.time)}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
        const SizedBox(width: 8),
        Icon(ok ? Icons.check_circle_rounded : Icons.error_outline_rounded, size: 20, color: ok ? Brand.success : cs.error),
      ]),
    );
  }
}
