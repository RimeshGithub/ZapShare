import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';

const _palette = [
  Color(0xFF2563EB), Color(0xFF1D4ED8), Color(0xFF0EA5E9), Color(0xFF4F46E5),
  Color(0xFF0F172A), Color(0xFF334155), Color(0xFF0284C7), Color(0xFF3B82F6),
];

/// Profile picture, or an automatic default avatar (coloured circle with initials)
/// when there is no picture or the file is missing/corrupt.
class ProfileAvatar extends StatelessWidget {
  final String name, seed;
  final String? path;
  final double radius;
  const ProfileAvatar({super.key, required this.name, required this.seed, this.path, this.radius = 28});

  String get _initials {
    final w = name.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).take(2);
    return w.map((e) => String.fromCharCode(e.runes.first)).join().toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final color = _palette[seed.codeUnits.fold<int>(7, (a, b) => a * 31 + b).abs() % _palette.length];
    final fallback = Container(
      width: radius * 2, height: radius * 2, color: color, alignment: Alignment.center,
      child: _initials.isEmpty
          ? Icon(Icons.person_rounded, color: Colors.white, size: radius * 1.2)
          : Text(_initials, style: TextStyle(color: Colors.white, fontSize: radius * 0.85, fontWeight: FontWeight.w700)),
    );
    final ok = path != null && File(path!).existsSync();
    return ClipOval(
      child: SizedBox(
        width: radius * 2, height: radius * 2,
        child: ok
            ? Image.file(File(path!), fit: BoxFit.cover, cacheWidth: (radius * 6).round(), errorBuilder: (_, __, ___) => fallback)
            : fallback,
      ),
    );
  }
}

/// The signed-in user's avatar, read from AppState.
class MyAvatar extends StatelessWidget {
  final double radius;
  const MyAvatar({super.key, this.radius = 24});
  @override
  Widget build(BuildContext context) {
    final a = context.watch<AppState>();
    return ProfileAvatar(name: a.displayName, seed: a.deviceId, path: a.validAvatar, radius: radius);
  }
}

/// Reusable profile form: avatar + display name + device name. Used by onboarding and Settings.
class ProfileForm extends StatefulWidget {
  final String initialUser, initialDevice, seed, submitLabel;
  final String? initialAvatar;
  final bool autofocus;
  final Future<void> Function(String user, String device, String? newAvatar, bool removeAvatar) onSubmit;
  const ProfileForm({
    super.key,
    required this.initialUser,
    required this.initialDevice,
    required this.seed,
    required this.submitLabel,
    required this.onSubmit,
    this.initialAvatar,
    this.autofocus = false,
  });
  @override
  State<ProfileForm> createState() => _ProfileFormState();
}

class _ProfileFormState extends State<ProfileForm> {
  final _key = GlobalKey<FormState>();
  late final _user = TextEditingController(text: widget.initialUser)..addListener(() => setState(() {}));
  late final _device = TextEditingController(text: widget.initialDevice);
  String? pending;
  bool removed = false, saving = false;

  bool get _desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  String? get _shown => removed ? null : (pending ?? widget.initialAvatar);

  @override
  void dispose() {
    _user.dispose();
    _device.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final r = await FilePicker.pickFile(type: FileType.image, dialogTitle: 'Choose a profile picture');
      final path = r == null ? null : await materializePicked(r);
      if (path != null) setState(() {
            pending = path;
            removed = false;
          });
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open that image')));
    }
  }

  void _remove() => setState(() {
        pending = null;
        removed = true;
      });

  Future<void> _tapAvatar() async {
    if (_desktop) return _pick(); // Windows: straight to the Explorer dialog
    await showModalBottomSheet<void>( // Android: gallery sheet
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose from gallery'), onTap: () { Navigator.pop(c); _pick(); }),
          if (_shown != null) ListTile(leading: const Icon(Icons.delete_outline_rounded), title: const Text('Remove photo'), onTap: () { Navigator.pop(c); _remove(); }),
        ]),
      ),
    );
  }

  Future<void> _submit() async {
    if (!_key.currentState!.validate()) return;
    setState(() => saving = true);
    try {
      await widget.onSubmit(_user.text.trim(), _device.text.trim(), pending, removed);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Form(
      key: _key,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Center(
          child: Tooltip(
            message: 'Choose profile picture',
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: _tapAvatar,
              child: Stack(children: [
                ProfileAvatar(name: _user.text, seed: widget.seed, path: _shown, radius: 54),
                Positioned(
                  right: 0, bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 3)),
                    child: Icon(Icons.photo_camera_rounded, size: 16, color: cs.onPrimary),
                  ),
                ),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(_shown == null ? 'Add a photo (optional)' : 'Tap to change photo', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        if (_shown != null) TextButton(onPressed: _remove, child: const Text('Remove photo')),
        const SizedBox(height: 16),
        TextFormField(
          controller: _user,
          autofocus: widget.autofocus,
          maxLength: 24,
          textInputAction: TextInputAction.next,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Your name', hintText: 'e.g. Alex', prefixIcon: Icon(Icons.person_outline_rounded)),
          validator: (v) {
            final t = (v ?? '').trim();
            if (t.isEmpty) return 'Please enter your name';
            if (t.length < 2) return 'Name must be at least 2 characters';
            return null;
          },
        ),
        const SizedBox(height: 10),
        TextFormField(
          controller: _device,
          maxLength: 32,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            labelText: 'Device name',
            // helperText: 'Detected automatically \u2014 shown to people nearby',
            prefixIcon: Icon(_desktop ? Icons.computer_rounded : Icons.smartphone_rounded),
          ),
          validator: (v) => (v ?? '').trim().isEmpty ? 'Device name can\u2019t be empty' : null,
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          height: 54,
          child: FilledButton(
            onPressed: saving ? null : _submit,
            child: saving
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                : Text(widget.submitLabel, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
        ),
      ]),
    );
  }
}
