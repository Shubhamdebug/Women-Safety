import '../features/safety_device/domain/safety_config.dart';

/// Decides WHEN the low-battery pre-alert fires. Pure logic (no plugins), so it
/// is easy to unit test.
///
/// One pre-alert per low-battery episode:
///  * it fires when the level is [threshold] or lower and the phone is not charging;
///  * after that it stays quiet until the level rises ABOVE [rearmAbove].
/// Plugging in and unplugging at 16% therefore does not text the guardians again.
class BatteryPreAlertPolicy {
  BatteryPreAlertPolicy({required this.threshold, required this.rearmAbove})
    : assert(threshold < rearmAbove);

  factory BatteryPreAlertPolicy.fromConfig(SafetyConfig config) =>
      BatteryPreAlertPolicy(
        threshold: config.batteryPreAlertThreshold,
        rearmAbove: config.batteryRearmThreshold,
      );

  final int threshold;
  final int rearmAbove;
  bool _armed = true;

  bool get armed => _armed;

  /// True exactly once per episode. Impossible levels are ignored.
  bool shouldFire({required int level, required bool charging}) {
    if (level < 0 || level > 100) return false;
    if (level > rearmAbove) {
      _armed = true;
      return false;
    }
    if (!_armed || charging || level > threshold) return false;
    _armed = false;
    return true;
  }

  /// The send did not reach the server: let the next check try again.
  void markFailed() => _armed = true;
}
