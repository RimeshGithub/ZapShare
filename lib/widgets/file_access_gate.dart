import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/device_library.dart';
import '../state/app_state.dart';
import 'ui.dart';

/// Android only: shows [child] when "All files access" is granted, otherwise an "Allow access" prompt.
/// Re-checks every second and when the app comes back to the foreground, so the prompt goes away
/// by itself as soon as the person grants access in system settings. On other platforms it is just [child].
class FileAccessGate extends StatefulWidget {
  final Widget child;
  final String message;
  const FileAccessGate({
    super.key,
    required this.child,
    this.message = 'Allow file access so ZapShare can save and show the files you receive.',
  });
  @override
  State<FileAccessGate> createState() => _FileAccessGateState();
}

class _FileAccessGateState extends State<FileAccessGate> with WidgetsBindingObserver {
  late final DeviceLibrary _lib;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _lib = context.read<AppState>().library;
    if (!Platform.isAndroid) return;
    WidgetsBinding.instance.addObserver(this);
    _lib.addListener(_changed);
    _poll = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && (!_lib.access || _lib.nativeMissing)) _lib.init();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _lib.init();
    });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _poll?.cancel();
    if (Platform.isAndroid) {
      _lib.removeListener(_changed);
      WidgetsBinding.instance.removeObserver(this);
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed && mounted) _lib.init();
  }

  @override
  Widget build(BuildContext context) {
    // Not Android, still checking, or helper missing: do not block the page (the Send page reports a missing helper).
    if (!Platform.isAndroid || !_lib.checked || _lib.nativeMissing || _lib.access) return widget.child;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const IconBadge(Icons.folder_open_rounded, size: 76),
          const SizedBox(height: 18),
          Text(widget.message, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 20),
          FilledButton(onPressed: _lib.requestAccess, child: const Text('Allow access')),
        ]),
      ),
    );
  }
}
