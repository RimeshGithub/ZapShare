import 'dart:io';
import 'package:app_settings/app_settings.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';

/// Android: returns true when Wi-Fi is on. If it is off, shows an "Open Wi-Fi settings" dialog and returns false
/// (the caller should not continue; the person comes back and tries again once Wi-Fi is on).
Future<bool> ensureWifiOrAsk(BuildContext context, String action) async {
  final a = context.read<AppState>();
  if (!Platform.isAndroid || await a.direct.wifiIsOn()) return true;
  if (!context.mounted) return false;
  final open = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      icon: const Icon(Icons.wifi_off_rounded),
      title: const Text('Wi‑Fi is off'),
      content: Text('Turn on Wi‑Fi to $action. Then come back and try again.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Open Wi‑Fi settings')),
      ],
    ),
  );
  if (open == true) await AppSettings.openAppSettings(type: AppSettingsType.wifi);
  return false;
}
