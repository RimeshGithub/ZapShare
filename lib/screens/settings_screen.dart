import '../widgets/instant_route.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/utils.dart';
import '../state/app_state.dart';
import '../widgets/profile_widgets.dart';
import '../widgets/ui.dart';
import 'profile_edit_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  Future<int> _dirSize(String d) async {
    var n = 0;
    try {
      await for (final e in Directory(d).list(recursive: true)) {
        if (e is File) n += await e.length();
      }
    } catch (_) {}
    return n;
  }

  /// A rounded group of rows separated by hairlines.
  Widget _group(BuildContext context, List<Widget> rows) {
    final cs = Theme.of(context).colorScheme;
    return SoftCard(
      padding: EdgeInsets.zero,
      child: Column(children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) Divider(height: 1, indent: 72, color: cs.outlineVariant),
          rows[i],
        ],
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
        return ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 28), children: [
          const ScreenHeader('Settings', padding: EdgeInsets.fromLTRB(0, 20, 0, 12)),

          // Profile
          SoftCard(
            padding: const EdgeInsets.all(18),
            onTap: () => Navigator.push(context, InstantRoute(builder: (_) => const ProfileEditScreen())),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: cs.primary.withOpacity(0.5), width: 2)),
                child: const MyAvatar(radius: 30),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(a.displayName.isEmpty ? 'Set up your profile' : a.displayName, style: t.titleLarge),
                  const SizedBox(height: 2),
                  Text(a.deviceName, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
              Container(
                width: 38, height: 38,
                decoration: BoxDecoration(color: cs.primary.withOpacity(0.12), shape: BoxShape.circle),
                child: Icon(Icons.edit_rounded, size: 18, color: cs.primary),
              ),
            ]),
          ),
          const SizedBox(height: 24),

          const SectionLabel('Storage'),
          _group(context, [
            _Row(
              icon: Icons.folder_outlined,
              title: 'Download location',
              subtitle: a.downloadDir,
              trailing: Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
              onTap: () async {
                final d = await FilePicker.getDirectoryPath();
                if (d != null) a.setDir(d);
              },
            ),
            FutureBuilder<int>(
              future: _dirSize(a.downloadDir),
              builder: (_, s) => _Row(
                icon: Icons.storage_outlined,
                title: 'Storage used by received files',
                subtitle: s.hasData ? fmtBytes(s.data!) : 'Calculating\u2026',
              ),
            ),
          ]),
          const SizedBox(height: 24),

          const SectionLabel('Appearance'),
          SoftCard(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const IconBadge(Icons.palette_outlined, size: 40),
                const SizedBox(width: 16),
                Text('Theme', style: t.titleSmall),
              ]),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<ThemeMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_outlined, size: 18), label: Text('Light')),
                    ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_outlined, size: 18), label: Text('Dark')),
                    ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto_outlined, size: 18), label: Text('System')),
                  ],
                  selected: {a.themeMode},
                  onSelectionChanged: (s) => a.setTheme(s.first),
                ),
              ),
            ]),
          ),
          // const SizedBox(height: 24),

          // const SectionLabel('Data'),
          // _group(context, [
          //   _Row(icon: Icons.delete_outline_rounded, title: 'Clear transfer history', color: cs.error, onTap: a.clearHistory),
          // ]),
        ]);
  }
}

class _Row extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color? color;
  const _Row({required this.icon, required this.title, this.subtitle, this.trailing, this.onTap, this.color});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(children: [
          IconBadge(icon, size: 40, color: color),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: t.titleSmall?.copyWith(color: color)),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
            ]),
          ),
          if (trailing != null) trailing!,
        ]),
      ),
    );
  }
}
