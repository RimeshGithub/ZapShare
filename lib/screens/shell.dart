import '../widgets/instant_route.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../core/utils.dart';
import '../widgets/ui.dart';
import '../state/app_state.dart';
import 'history_screen.dart';
import 'received_screen.dart';
import 'home_screen.dart';
import 'desktop_send_screen.dart';
import 'send_screen.dart';
import 'settings_screen.dart';
import 'transfer_screen.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  late AppState _app;
  int _seenTick = 0;
  bool _transferOpen = false;

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    _seenTick = _app.transferViewTick;
    _app.addListener(_check);
  }

  @override
  void dispose() {
    _app.removeListener(_check);
    super.dispose();
  }

  /// Transfers have no nav tab: while files are moving the transfers screen opens as its own page.
  void _check() {
    if (_app.transferViewTick == _seenTick) return;
    _seenTick = _app.transferViewTick;
    final clear = _app.transferViewClear;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _transferOpen) return;
      final nav = Navigator.of(context);
      if (clear) nav.popUntil((r) => r.isFirst);
      _transferOpen = true;
      nav.push(InstantRoute(builder: (_) => const TransferScreen())).whenComplete(() => _transferOpen = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    const dest = [
      (Icons.home_outlined, Icons.home_rounded, 'Home'),
      (Icons.folder_outlined, Icons.folder_rounded, 'Files'),
      (Icons.swap_vert_rounded, Icons.swap_vert_rounded, 'Transfers'),
      (Icons.download_outlined, Icons.download_rounded, 'Received'),
      (Icons.settings_outlined, Icons.settings_rounded, 'Settings'),
      (Icons.history_rounded, Icons.history_rounded, 'History'),
    ];
    final pages = [
      const HomeScreen(),
      Platform.isWindows ? const DesktopSendScreen() : const SendScreen(),
      const SizedBox.shrink(), // (index 2: transfers now open as their own screen)
      const ReceivedScreen(),
      const SettingsScreen(),
      const HistoryScreen(),
    ];
    // The Files/Send page (index 1) stays reachable from Home's Send button but has no nav entry.
    const visible = [0, 3, 5, 4];
    final navIndex = a.tab == 1 ? 0 : visible.indexOf(a.tab);
    final navDest = [for (final i in visible) dest[i]];
    // Every main tab shares one max content width (the Files/Send page lays itself out).
    final page = a.tab == 1
        ? pages[a.tab]
        : Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: kContentMaxWidth), child: pages[a.tab]),
          );
    final body = KeyedSubtree(key: ValueKey(a.tab), child: page);
    return PopScope(
      canPop: a.tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) a.tab = 0;
      },
      child: LayoutBuilder(builder: (context, c) {
      final cs = Theme.of(context).colorScheme;
      if (c.maxWidth >= 720) {
        final extended = c.maxWidth >= 1100;
        return Scaffold(
          body: Row(children: [
            DecoratedBox(
              decoration: BoxDecoration(color: cs.surface, border: Border(right: BorderSide(color: cs.outlineVariant))),
              child: _SideNav(
                selectedIndex: navIndex,
                onSelected: (i) => a.tab = visible[i],
                extended: extended,
                items: navDest,
                leading: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 20, 8, 20),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const BrandMark(size: 35),
                    if (extended) ...[
                      const SizedBox(width: 12),
                      Text('ZapShare', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                    ],
                  ]),
                ),
              ),
            ),
            Expanded(child: body),
          ]),
        );
      }
      return Scaffold(
        body: SafeArea(child: body),
        bottomNavigationBar: DecoratedBox(
          decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant))),
          child: _BottomNav(
            selectedIndex: navIndex,
            onSelected: (i) => a.tab = visible[i],
            items: navDest,
          ),
        ),
      );
    }));
  }
}

/// Compact bottom bar. Change [_gap] to control the space between icon and label.
class _BottomNav extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final List<(IconData, IconData, String)> items;
  const _BottomNav({required this.selectedIndex, required this.onSelected, required this.items});

  static const double _gap = 1;        // icon <-> text gap
  static const double _iconSize = 24;
  static const double _vPad = 8;       // top/bottom padding of the bar

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      child: SafeArea(
        top: false,
        child: Row(children: [
          for (var i = 0; i < items.length; i++)
            Expanded(
              child: InkWell(
                onTap: () => onSelected(i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: _vPad),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
                      decoration: ShapeDecoration(
                        shape: const StadiumBorder(),
                        color: i == selectedIndex ? cs.primaryContainer : Colors.transparent,
                      ),
                      child: Icon(
                        i == selectedIndex ? items[i].$2 : items[i].$1,
                        size: _iconSize,
                        color: i == selectedIndex ? cs.primary : cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: _gap),
                    Text(
                      items[i].$3,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: i == selectedIndex ? FontWeight.w700 : FontWeight.w500,
                        color: i == selectedIndex ? cs.primary : cs.onSurfaceVariant,
                      ),
                    ),
                  ]),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Side nav for wide screens (Windows / tablets). Tweak the constants to change spacing.
class _SideNav extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool extended;
  final Widget leading;
  final List<(IconData, IconData, String)> items;
  const _SideNav({required this.selectedIndex, required this.onSelected, required this.extended, required this.leading, required this.items});

  static const double _iconTextGap = 15;   // extended mode: horizontal gap between icon and text
  static const double _stackGap = 2;      // collapsed mode: vertical gap between icon and text
  static const double _itemHPad = 14;     // horizontal padding inside each item
  static const double _itemVPad = 10;     // vertical padding inside each item
  static const double _itemSpacing = 4;   // space between items
  static const double _collapsedWidth = 100;
  static const double _extendedWidth = 200;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: extended ? _extendedWidth : _collapsedWidth,
      child: Column(children: [
        leading,
        for (var i = 0; i < items.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: _itemSpacing / 2),
            child: _item(context, cs, i),
          ),
      ]),
    );
  }

  Widget _item(BuildContext context, ColorScheme cs, int i) {
    final sel = i == selectedIndex;
    final color = sel ? cs.primary : cs.onSurfaceVariant;
    final icon = Icon(sel ? items[i].$2 : items[i].$1, size: 24, color: color);
    final label = Text(items[i].$3,
        style: TextStyle(fontSize: extended ? 14 : 12, fontWeight: sel ? FontWeight.w700 : FontWeight.w500, color: color));
    return Material(
      color: sel ? cs.primaryContainer : Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onSelected(i),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: _itemHPad, vertical: _itemVPad),
          child: extended
              ? Row(children: [icon, const SizedBox(width: _iconTextGap), Flexible(child: label)])
              : Column(mainAxisSize: MainAxisSize.min, children: [icon, const SizedBox(height: _stackGap), label]),
        ),
      ),
    );
  }
}