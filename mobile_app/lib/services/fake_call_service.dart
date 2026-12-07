import 'dart:async';
import 'package:flutter/foundation.dart';

/// Makes a Timer. Tests pass a fake one so they never have to wait.
typedef TimerFactory = Timer Function(Duration delay, void Function() callback);

/// Called when the scheduled time arrives. Returns true if the incoming-call
/// screen was opened, false if this is not a good moment (the call is dropped).
typedef RingHandler = bool Function(FakeCallConfig config);

/// Who is "calling" and how long to wait before the phone rings.
class FakeCallConfig {
  const FakeCallConfig({required this.name, this.number = '', required this.delay});
  final String name;
  final String number; // only shown on screen, never dialled
  final Duration delay;
}

/// idle -> scheduled -> ringing -> inCall -> idle
enum FakeCallPhase { idle, scheduled, ringing, inCall }

/// Holds the fake call from "scheduled" until it ends. It has no UI and does
/// not touch the phone hardware, so the whole life cycle can be unit tested.
/// The timer only runs while the app process is alive (same limit as the shake
/// sensor); ringing with the phone locked needs a notification, a later step.
class FakeCallService extends ChangeNotifier {
  FakeCallService({TimerFactory? timerFactory, DateTime Function()? clock})
      : _newTimer = timerFactory ?? Timer.new,
        _now = clock ?? DateTime.now;

  static final FakeCallService I = FakeCallService();

  final TimerFactory _newTimer;
  final DateTime Function() _now;
  Timer? _timer;
  RingHandler? _onRing;

  FakeCallPhase _phase = FakeCallPhase.idle;
  FakeCallConfig? _config;
  DateTime? _ringsAt;
  DateTime? _answeredAt;

  FakeCallPhase get phase => _phase;
  FakeCallConfig? get config => _config;
  DateTime? get ringsAt => _ringsAt;
  bool get isScheduled => _phase == FakeCallPhase.scheduled;

  /// How long the call has been answered. Zero before it is answered.
  Duration get talkTime {
    final a = _answeredAt;
    return a == null ? Duration.zero : _now().difference(a);
  }

  /// Schedules a call, replacing one that is still waiting. Returns false (and
  /// changes nothing) if a call is ringing or in progress right now.
  bool schedule(FakeCallConfig cfg, RingHandler onRing) {
    if (_phase == FakeCallPhase.ringing || _phase == FakeCallPhase.inCall) {
      return false;
    }
    _timer?.cancel();
    _config = cfg;
    _onRing = onRing;
    _ringsAt = _now().add(cfg.delay);
    _answeredAt = null;
    _phase = FakeCallPhase.scheduled;
    _timer = _newTimer(cfg.delay, _ring);
    notifyListeners();
    return true;
  }

  void _ring() {
    if (_phase != FakeCallPhase.scheduled) return;
    final cfg = _config;
    final handler = _onRing;
    _timer = null;
    _ringsAt = null;
    _onRing = null;
    _phase = FakeCallPhase.ringing;
    notifyListeners();
    if (cfg == null || handler == null || !handler(cfg)) _reset();
  }

  /// Cancels a call that has not rung yet.
  void cancel() {
    if (_phase == FakeCallPhase.scheduled) _reset();
  }

  /// The user answered. Only valid while ringing.
  void answer() {
    if (_phase != FakeCallPhase.ringing) return;
    _answeredAt = _now();
    _phase = FakeCallPhase.inCall;
    notifyListeners();
  }

  /// Declined, missed, or hung up: back to idle.
  void end() {
    if (_phase != FakeCallPhase.idle) _reset();
  }

  void _reset() {
    _timer?.cancel();
    _timer = null;
    _onRing = null;
    _config = null;
    _ringsAt = null;
    _answeredAt = null;
    _phase = FakeCallPhase.idle;
    notifyListeners();
  }
}
