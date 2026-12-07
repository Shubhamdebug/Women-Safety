import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import '../config/routes.dart';
import '../config/theme.dart';
import '../services/app_state.dart';
import '../widgets/common.dart';

/// S13 Permissions & Setup. Shown on first login, and from Home / Profile.
/// Arrow: done -> S03 Home.
class S13Permissions extends StatefulWidget {
  const S13Permissions({super.key});
  @override
  State<S13Permissions> createState() => _S13PermissionsState();
}

class _S13PermissionsState extends State<S13Permissions>
    with WidgetsBindingObserver {
  static const reasons = {
    'Location': 'Share your position with contacts during an SOS or live sharing.',
    'Notifications': 'Show SOS and live sharing status.',
    'Motion sensors': 'Detect a shake to start the SOS countdown.',
    'SMS': 'Send emergency SMS alerts directly from your phone SIM.',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncFromOs();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _syncFromOs();
    }
  }

  Future<void> _syncFromOs() async {
    final s = AppState.I;
    try {
      s.permissions['Location'] = await Permission.locationWhenInUse.isGranted;
      s.permissions['Notifications'] = await Permission.notification.isGranted;
      s.permissions['Motion sensors'] = s.sensorAvailable;
      s.permissions['SMS'] = await Permission.sms.isGranted;
      s.changed();
    } catch (_) {
      // Non-Android / unit test environments without permission plugin.
    }
  }

  Future<void> _toggle(String key, bool value) async {
    final s = AppState.I;
    if (key == 'Motion sensors') {
      s.shakeProtection = value && s.sensorAvailable;
      s.permissions[key] = s.shakeProtection;
      s.changed();
      return;
    }
    if (!value) {
      // OS permissions are revoked in system settings; guide the user there.
      await openAppSettings();
      return;
    }

    final Permission? perm = switch (key) {
      'Location' => Permission.locationWhenInUse,
      'Notifications' => Permission.notification,
      'SMS' => Permission.sms,
      _ => null,
    };
    if (perm == null) return;

    try {
      final status = await perm.request();
      if (status.isPermanentlyDenied && mounted) {
        snack(context, 'Allow $key in phone settings to enable this feature.');
        await openAppSettings();
      }
      s.permissions[key] = await perm.isGranted;
      s.changed();
    } catch (_) {
      s.permissions[key] = value;
      s.changed();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.I,
      builder: (context, _) {
        final s = AppState.I;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Permissions & setup'),
            automaticallyImplyLeading: s.setupDone,
          ),
          body: SafeArea(
            child: Column(children: [
              Expanded(
                child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(bottom: 16),
                        child: Text(
                          'Allow these phone permissions so KAVACH can share your location, show status notifications, detect shakes, and send emergency SMS from your phone.',
                          style: TextStyle(color: AppColors.muted),
                        ),
                      ),
                      ...s.permissions.keys.map((k) => AppCard(
                            child: Row(children: [
                              Expanded(
                                child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(k,
                                          style: const TextStyle(
                                              fontSize: 17,
                                              fontWeight: FontWeight.w700)),
                                      Text(reasons[k] ?? '',
                                          style: const TextStyle(
                                              color: AppColors.muted,
                                              fontSize: 14)),
                                    ]),
                              ),
                              Switch(
                                value: s.permissions[k]!,
                                onChanged: (v) => _toggle(k, v),
                              ),
                            ]),
                          )),
                    ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: FilledButton(
                  onPressed: () {
                    s.setupDone = true;
                    Navigator.pushNamedAndRemoveUntil(
                        context, Routes.home, (_) => false);
                  },
                  child: const Text('Done'),
                ),
              ),
            ]),
          ),
        );
      },
    );
  }
}
