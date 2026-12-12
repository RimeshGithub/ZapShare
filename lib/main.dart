import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'core/theme.dart';
import 'screens/onboarding_screen.dart';
import 'screens/shell.dart';
import 'screens/storage_access_screen.dart';
import 'state/app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final app = AppState();
  await app.init();
  runApp(ChangeNotifierProvider.value(value: app, child: const ZapShareApp()));
}

/// Removes the desktop scrollbar everywhere (scrolling itself still works).
class NoScrollbarBehavior extends MaterialScrollBehavior {
  const NoScrollbarBehavior();
  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;
}

class ZapShareApp extends StatelessWidget {
  const ZapShareApp({super.key});
  @override
  Widget build(BuildContext context) {
    final mode = context.select<AppState, ThemeMode>((a) => a.themeMode);
    final onboarded = context.select<AppState, bool>((a) => a.onboarded);
    final storageDone = context.select<AppState, bool>((a) => a.storageStepDone);
    return MaterialApp(
      title: 'ZapShare',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: mode,
      scrollBehavior: const NoScrollbarBehavior(),
      themeAnimationDuration: const Duration(milliseconds: 300),
      themeAnimationCurve: Curves.easeInOut,
      builder: (context, child) {
        final cs = Theme.of(context).colorScheme;
        final dark = Theme.of(context).brightness == Brightness.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: cs.surface,
            systemNavigationBarDividerColor: Colors.transparent,
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            decoration: BoxDecoration(gradient: Brand.background(Theme.of(context).brightness)),
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
      home: !onboarded
          ? const OnboardingScreen(key: ValueKey('onboarding'))
          : !storageDone
              ? const StorageAccessScreen(key: ValueKey('storage'))
              : const Shell(key: ValueKey('shell')),
    );
  }
}
