import 'dart:io';
import 'package:flutter/material.dart';
import '../core/theme.dart';

/// "Direct connection" button, styled per platform:
///  - Windows: large filled button (matches the desktop "Continue" button).
///  - Android: compact outlined button (unchanged).
class DirectConnectButton extends StatelessWidget {
  const DirectConnectButton({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    const icon = Icon(Icons.wifi_tethering_rounded);
    const label = Text('Direct connection using Wi‑Fi direct or hotspot');

    if (Platform.isWindows) {
      return Tooltip(
        message: 'Connect directly using Wi‑Fi direct or hotspot (no internet needed)',
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            minimumSize: const Size(240, 52),
            padding: const EdgeInsets.symmetric(horizontal: 24),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Brand.radiusLg)),
          ),
          onPressed: onPressed,
          icon: icon,
          label: label,
        ),
      );
    }

    return OutlinedButton.icon(onPressed: onPressed, icon: icon, label: label);
  }
}
