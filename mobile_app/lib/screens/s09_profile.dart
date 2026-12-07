import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../config/routes.dart';
import '../config/theme.dart';
import '../services/app_state.dart';
import '../services/server_discovery.dart';
import '../widgets/common.dart';
import '../widgets/server_settings_dialog.dart';

/// S09 Profile. Arrow: log out -> S01 Login.
class S09Profile extends StatefulWidget {
  const S09Profile({super.key});
  @override
  State<S09Profile> createState() => _S09State();
}

class _S09State extends State<S09Profile> {
  final _key = GlobalKey<FormState>();
  late final TextEditingController _name =
      TextEditingController(text: AppState.I.user?.name ?? '');
  late final TextEditingController _phone =
      TextEditingController(text: AppState.I.user?.phone ?? '');
  late final TextEditingController _email =
      TextEditingController(text: AppState.I.user?.email ?? '');
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _phone, _email]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_key.currentState!.validate()) return;
    setState(() => _busy = true);
    final err = await AppState.I
        .updateProfile(_name.text.trim(), _phone.text.trim(), _email.text.trim());
    if (!mounted) return;
    setState(() => _busy = false);
    snack(context, err ?? 'Profile saved');
  }

  void _logout() {
    AppState.I.logout();
    Navigator.pushNamedAndRemoveUntil(context, Routes.login, (_) => false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Profile')),
        body: SafeArea(
          child: Form(
            key: _key,
            child: ListView(padding: const EdgeInsets.all(24), children: [
              AppField(label: 'Full name', controller: _name,
                  validator: (v) => Validators.required(v, 'Name')),
              AppField(label: 'Phone number', controller: _phone,
                  keyboard: TextInputType.phone, validator: Validators.phone),
              AppField(label: 'Email (optional)', controller: _email,
                  keyboard: TextInputType.emailAddress,
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? null : Validators.email(v)),
              FilledButton(
                  onPressed: _busy ? null : _save,
                  child: Text(_busy ? 'Saving...' : 'Save changes')),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Permissions & setup',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pushNamed(context, Routes.permissions),
              ),
              ListenableBuilder(
                listenable: ServerDiscovery.I,
                builder: (context, _) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Server connection',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                    '${ServerDiscovery.I.activeUrl} (${ServerDiscovery.I.lastMethod})',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => showServerSettingsDialog(context),
                ),
              ),
              if (kDebugMode)
                ListenableBuilder(
                  listenable: AppState.I,
                  builder: (context, _) => SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Demo: device is online'),
                    subtitle: const Text('Turn off to test the offline SOS path'),
                    value: AppState.I.online,
                    onChanged: (v) {
                      AppState.I.online = v;
                      AppState.I.changed();
                    },
                  ),
                ),
              const Divider(height: 32),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.red,
                    side: const BorderSide(color: AppColors.red, width: 1.2)),
                onPressed: _logout,
                child: const Text('Log out'),
              ),
            ]),
          ),
        ),
      );
}
