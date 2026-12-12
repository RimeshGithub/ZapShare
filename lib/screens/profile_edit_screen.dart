import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../widgets/profile_widgets.dart';

class ProfileEditScreen extends StatelessWidget {
  const ProfileEditScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final a = context.read<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Edit profile')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ProfileForm(
              initialUser: a.displayName,
              initialDevice: a.deviceName,
              initialAvatar: a.validAvatar,
              seed: a.deviceId,
              submitLabel: 'Save changes',
              onSubmit: (u, d, av, rm) async {
                await a.saveProfile(user: u, device: d, newAvatar: av, removeAvatar: rm);
                if (context.mounted) {
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profile updated')));
                }
              },
            ),
          ),
        ),
      ),
    );
  }
}
