import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../state/app_state.dart';
import '../widgets/profile_widgets.dart';
import '../widgets/ui.dart';

class OnboardingScreen extends StatelessWidget {
  const OnboardingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final a = context.read<AppState>();
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;

    Widget brand({required bool onDark}) {
      final fg = onDark ? Colors.white : cs.onSurface;
      Widget feat(IconData i, String text) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 34, height: 34,
                decoration: BoxDecoration(color: (onDark ? Colors.white : cs.primary).withOpacity(onDark ? 0.10 : 0.10), borderRadius: BorderRadius.circular(11)),
                child: Icon(i, color: onDark ? const Color(0xFF93B4FF) : cs.primary, size: 18),
              ),
              const SizedBox(width: 12),
              Text(text, style: TextStyle(color: fg.withOpacity(0.9), fontWeight: FontWeight.w500)),
            ]),
          );
      return Column(mainAxisSize: MainAxisSize.min, children: [
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.6, end: 1),
          duration: const Duration(milliseconds: 700),
          curve: Curves.easeOutBack,
          builder: (_, v, child) => Transform.scale(scale: v, child: child),
          child: const BrandMark(size: 84),
        ),
        const SizedBox(height: 22),
        Text('Welcome to ZapShare', textAlign: TextAlign.center, style: t.headlineMedium?.copyWith(color: fg)),
        const SizedBox(height: 8),
        Text('Send files to nearby devices \u2014 fast, offline and free.', textAlign: TextAlign.center, style: TextStyle(color: fg.withOpacity(0.7), fontSize: 16, height: 1.4)),
      ]);
    }

    final card = TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 700),
      curve: Curves.easeOutCubic,
      builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 30 * (1 - v)), child: child)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Container(
          padding: const EdgeInsets.all(26),
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(Brand.radiusLg),
            border: Border.all(color: cs.outlineVariant),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 32, offset: const Offset(0, 14))],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Set up your profile', style: t.titleLarge?.copyWith(fontSize: 22)),
            const SizedBox(height: 4),
            Text('Only your name is required.', style: TextStyle(color: cs.onSurfaceVariant)),
            const SizedBox(height: 22),
            ProfileForm(
              initialUser: a.displayName,
              initialDevice: a.deviceName,
              seed: a.deviceId,
              submitLabel: 'Continue',
              autofocus: a.isDesktop,
              onSubmit: (u, d, av, rm) => a.saveProfile(user: u, device: d, newAvatar: av, removeAvatar: rm),
            ),
          ]),
        ),
      ),
    );

    return Scaffold(
      body: LayoutBuilder(builder: (context, c) {
        if (c.maxWidth >= 900) {
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              // Every layer is sized by the column itself (StackFit.expand + Positioned.fill), not by the
              // brand content in the middle, so the gradient and the decorative circles cover the whole panel.
              child: ClipRect(
                child: Stack(fit: StackFit.expand, children: [
                  const Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(gradient: Brand.darkGradient))),
                  Positioned(
                    top: -120, left: -120,
                    child: Container(width: 380, height: 380, decoration: BoxDecoration(shape: BoxShape.circle, color: Brand.blue.withOpacity(0.22))),
                  ),
                  Positioned(
                    bottom: -140, right: -100,
                    child: Container(width: 340, height: 340, decoration: BoxDecoration(shape: BoxShape.circle, color: Brand.blueBright.withOpacity(0.12))),
                  ),
                  Positioned.fill(
                    child: Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(48),
                        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: brand(onDark: true)),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
            Expanded(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(32), child: card))),
          ]);
        }
        return SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(children: [brand(onDark: false), const SizedBox(height: 28), card]),
            ),
          ),
        );
      }),
    );
  }
}