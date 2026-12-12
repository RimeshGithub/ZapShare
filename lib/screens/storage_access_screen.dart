import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../state/app_state.dart';
import '../widgets/ui.dart';

/// Android only: shown once, right after the profile step, to ask for access to files.
/// "Allow access" opens the system page; when the person comes back with access granted this screen
/// closes by itself and the file scan starts. "Not now" skips it (the Send screen can ask again later).
class StorageAccessScreen extends StatefulWidget {
  const StorageAccessScreen({super.key});
  @override
  State<StorageAccessScreen> createState() => _StorageAccessScreenState();
}

class _StorageAccessScreenState extends State<StorageAccessScreen> with WidgetsBindingObserver {
  bool _asked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Already allowed (e.g. an app update on a phone that granted it before): skip straight to the app.
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    if (!mounted) return;
    final a = context.read<AppState>();
    if (await a.library.hasAccess()) {
      await a.finishStorageStep(); // also starts the file scan
    }
  }

  Future<void> _allow() async {
    setState(() => _asked = true);
    await context.read<AppState>().library.requestAccess();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    Widget point(IconData i, String text) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            IconBadge(i, size: 36),
            const SizedBox(width: 12),
            Expanded(child: Text(text, style: TextStyle(color: cs.onSurface.withOpacity(0.85)))),
          ]),
        );
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Center(child: BrandMark(size: 72)),
                const SizedBox(height: 22),
                Text('Allow access to your files', textAlign: TextAlign.center, style: t.headlineSmall),
                const SizedBox(height: 8),
                Text(
                  'ZapShare needs permission to see the files on this phone so you can pick them to send and save the ones you receive.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.onSurfaceVariant, height: 1.4),
                ),
                const SizedBox(height: 22),
                point(Icons.folder_open_rounded, 'Browse photos, videos, music and documents'),
                point(Icons.download_done_rounded, 'Save received files to the ZapShare folder'),
                point(Icons.lock_outline_rounded, 'Your files never leave your device except when you send them'),
                const SizedBox(height: 26),
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  onPressed: _allow,
                  child: Text(_asked ? 'Open settings again' : 'Allow access'),
                ),
                if (_asked)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text('Turn on “Allow access to manage all files”, then come back to ZapShare.',
                        textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                  ),
                const SizedBox(height: 6),
                TextButton(onPressed: () => context.read<AppState>().finishStorageStep(scan: false), child: const Text('Not now')),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
