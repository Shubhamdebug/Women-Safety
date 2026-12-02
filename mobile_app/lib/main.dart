import 'dart:async';

import 'package:flutter/material.dart';
import 'config/routes.dart';
import 'config/theme.dart';
import 'services/app_state.dart';
import 'services/battery_monitor.dart';
import 'services/plugin_battery_source.dart';
import 'services/shake_service.dart';
import 'widgets/low_battery_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Stay logged in across restarts: skip Login if a valid saved session exists.
  final loggedIn = await AppState.I.restoreSession();
  runApp(SafetyApp(
    initialRoute: loggedIn
        ? (AppState.I.setupDone ? Routes.home : Routes.permissions)
        : Routes.login,
    // An SOS that never reached the server: open Home with the SOS status
    // screen on top, which sends it again.
    resumeSos: loggedIn && AppState.I.resumedPendingSos,
  ));
  // Listen for a shake while the app is open. openShakeCountdown() checks
  // whether a shake is allowed right now (logged in, toggle ON, no SOS running).
  ShakeService.I.start(
    onShake: openShakeCountdown,
    onAvailability: (ok) {
      AppState.I.sensorAvailable = ok;
      AppState.I.changed();
    },
  );
  // Low-battery pre-alert: one warning on this phone + one text to the guardians
  // per low-battery episode (not an SOS).
  final warned = <String>{};
  BatteryMonitor(
    source: PluginBatterySource(),
    onLow: (id, level) async {
      final sent = await AppState.I.sendBatteryPreAlert(id, level);
      if (AppState.I.user != null && warned.add(id)) {
        unawaited(warnLowBattery(level, contactsNotified: sent));
      }
      return sent;
    },
  ).start();
}

class SafetyApp extends StatelessWidget {
  const SafetyApp({super.key, this.initialRoute = Routes.login, this.resumeSos = false});
  final String initialRoute;
  final bool resumeSos;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'KAVACH',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        navigatorKey: navigatorKey,
        initialRoute: initialRoute, // Login unless a saved session was restored
        onGenerateInitialRoutes: resumeSos
            ? (_) => <Route<dynamic>>[
                  MaterialPageRoute(
                      settings: const RouteSettings(name: Routes.home),
                      builder: appRoutes[Routes.home]!),
                  MaterialPageRoute(
                      settings: const RouteSettings(name: Routes.sosStatus),
                      builder: appRoutes[Routes.sosStatus]!),
                ]
            : null,
        routes: appRoutes,
      );
}
