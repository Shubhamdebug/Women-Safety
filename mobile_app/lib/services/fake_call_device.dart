import 'dart:async';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Everything a fake call needs from the phone: the ringtone, a buzz, and
/// keeping the screen on. The ringtone is played by MainActivity.kt through a
/// small channel. Every call is wrapped so a device without a ringtone (or a
/// platform without the channel) can never crash the app.
class FakeCallDevice {
  FakeCallDevice._();
  static final FakeCallDevice I = FakeCallDevice._();

  static const _ringer = MethodChannel('wsa/fake_call_ringer');
  Timer? _buzz;

  Future<void> _safe(Future<void> Function() f) async {
    try {
      await f();
    } catch (_) {}
  }

  void startRinging() {
    stopRinging();
    _safe(() => _ringer.invokeMethod<void>('start'));
    HapticFeedback.heavyImpact();
    _buzz = Timer.periodic(
        const Duration(seconds: 1), (_) => HapticFeedback.heavyImpact());
  }

  void stopRinging() {
    _buzz?.cancel();
    _buzz = null;
    _safe(() => _ringer.invokeMethod<void>('stop'));
  }

  void keepScreenOn(bool on) =>
      _safe(() async => on ? WakelockPlus.enable() : WakelockPlus.disable());
}
