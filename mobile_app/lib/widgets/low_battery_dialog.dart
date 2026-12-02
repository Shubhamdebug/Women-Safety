import 'package:flutter/material.dart';

import '../config/routes.dart';

/// The "me" half of the pre-alert: a warning on the phone itself.
Future<void> warnLowBattery(int level, {required bool contactsNotified}) async {
  // The overlay context sits below the Navigator, so showDialog can find it.
  final context = navigatorKey.currentState?.overlay?.context;
  if (context == null) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.battery_alert),
      title: Text('Battery low ($level%)'),
      content: Text(
        contactsNotified
            ? 'Your emergency contacts were told your battery is low, with your '
                  'last known location. This is not an SOS. Please charge your phone.'
            : 'We could not reach your emergency contacts yet (no connection). '
                  'We will keep trying. Please charge your phone.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}
