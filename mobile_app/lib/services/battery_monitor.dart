import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:uuid/uuid.dart';

import '../features/safety_device/domain/safety_config.dart';
import 'battery_prealert_policy.dart';

abstract interface class BatterySource {
  Future<int> level();
  Future<bool> isCharging();
}

/// Called when the battery is low. Return true once the pre-alert reached the
/// server (or the server already had it); false makes the monitor try again.
typedef LowBatteryHandler = Future<bool> Function(String eventId, int level);

/// Checks the battery every [interval] and when the app returns to the screen.
/// Only runs while the app process is alive (open, or kept alive by the SOS
/// tracking service). It cannot wake a phone whose app was force-stopped.
class BatteryMonitor with WidgetsBindingObserver {
  BatteryMonitor({
    required BatterySource source,
    required LowBatteryHandler onLow,
    BatteryPreAlertPolicy? policy,
    this.interval = const Duration(minutes: 1),
    String Function()? newId,
  }) : _source = source,
       _onLow = onLow,
       _policy =
           policy ?? BatteryPreAlertPolicy.fromConfig(const SafetyConfig()),
       _newId = newId ?? (() => const Uuid().v4());

  final BatterySource _source;
  final LowBatteryHandler _onLow;
  final BatteryPreAlertPolicy _policy;
  final String Function() _newId;
  final Duration interval;

  Timer? _timer;
  bool _checking = false;
  // Kept until the server has the alert, so a retry is a duplicate, not a second text.
  String? _episodeId;

  void start() {
    if (_timer != null) return;
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(interval, (_) => unawaited(check()));
    unawaited(check());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    WidgetsBinding.instance.removeObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(check());
  }

  Future<void> check() async {
    if (_checking) return;
    _checking = true;
    try {
      final level = await _source.level();
      final charging = await _source.isCharging();
      if (level > _policy.rearmAbove) _episodeId = null; // a new episode gets a new id
      if (!_policy.shouldFire(level: level, charging: charging)) return;
      final id = _episodeId ??= _newId();
      var delivered = false;
      try {
        delivered = await _onLow(id, level);
      } catch (_) {
        delivered = false;
      }
      if (delivered) {
        _episodeId = null;
      } else {
        _policy.markFailed();
      }
    } catch (_) {
      // Battery unreadable here (emulator, desktop): try again next time.
    } finally {
      _checking = false;
    }
  }
}
