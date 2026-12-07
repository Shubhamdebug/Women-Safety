import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:wsa_app/services/fake_call_service.dart';

/// A timer that only fires when the test says so.
class FakeTimer implements Timer {
  FakeTimer(this.callback);
  final void Function() callback;
  bool cancelled = false;
  bool fired = false;

  void fire() {
    if (cancelled || fired) return;
    fired = true;
    callback();
  }

  @override
  void cancel() => cancelled = true;
  @override
  bool get isActive => !cancelled && !fired;
  @override
  int get tick => fired ? 1 : 0;
}

void main() {
  late List<FakeTimer> timers;
  late List<Duration> delays;
  late DateTime now;
  late FakeCallService svc;
  late List<FakeCallConfig> rang;
  var accept = true;

  const mom = FakeCallConfig(name: 'Mom', number: '12345', delay: Duration(seconds: 30));
  const dad = FakeCallConfig(name: 'Dad', delay: Duration(minutes: 1));

  bool onRing(FakeCallConfig c) {
    rang.add(c);
    return accept;
  }

  setUp(() {
    timers = [];
    delays = [];
    rang = [];
    accept = true;
    now = DateTime(2026, 12, 2, 8, 0, 0);
    svc = FakeCallService(
      clock: () => now,
      timerFactory: (d, cb) {
        delays.add(d);
        final t = FakeTimer(cb);
        timers.add(t);
        return t;
      },
    );
  });

  test('schedule waits for the delay and does not ring early', () {
    expect(svc.schedule(mom, onRing), isTrue);
    expect(svc.phase, FakeCallPhase.scheduled);
    expect(svc.isScheduled, isTrue);
    expect(delays.single, const Duration(seconds: 30));
    expect(svc.ringsAt, DateTime(2026, 12, 2, 8, 0, 30));
    expect(rang, isEmpty);
  });

  test('when the timer fires the phone rings once with the right caller', () {
    svc.schedule(mom, onRing);
    timers.single.fire();
    expect(svc.phase, FakeCallPhase.ringing);
    expect(rang.single.name, 'Mom');
    expect(svc.ringsAt, isNull);
  });

  test('if the app cannot show the call it is dropped back to idle', () {
    accept = false;
    svc.schedule(mom, onRing);
    timers.single.fire();
    expect(svc.phase, FakeCallPhase.idle);
    expect(svc.config, isNull);
  });

  test('cancel before ringing stops the call for good', () {
    svc.schedule(mom, onRing);
    svc.cancel();
    expect(svc.phase, FakeCallPhase.idle);
    expect(timers.single.cancelled, isTrue);
    timers.single.fire(); // a late timer must do nothing
    expect(rang, isEmpty);
  });

  test('scheduling again replaces the waiting call', () {
    svc.schedule(mom, onRing);
    svc.schedule(dad, onRing);
    expect(timers.first.cancelled, isTrue);
    timers.first.fire();
    expect(rang, isEmpty);
    timers.last.fire();
    expect(rang.single.name, 'Dad');
  });

  test('cannot schedule while ringing or in a call', () {
    svc.schedule(mom, onRing);
    timers.single.fire();
    expect(svc.schedule(dad, onRing), isFalse);
    expect(svc.config!.name, 'Mom');
    svc.answer();
    expect(svc.schedule(dad, onRing), isFalse);
  });

  test('answer starts the call timer, end returns to idle', () {
    svc.schedule(mom, onRing);
    timers.single.fire();
    expect(svc.talkTime, Duration.zero);
    svc.answer();
    expect(svc.phase, FakeCallPhase.inCall);
    now = now.add(const Duration(seconds: 75));
    expect(svc.talkTime, const Duration(seconds: 75));
    svc.end();
    expect(svc.phase, FakeCallPhase.idle);
    expect(svc.config, isNull);
    expect(svc.talkTime, Duration.zero);
  });

  test('answer is ignored unless the phone is ringing', () {
    svc.schedule(mom, onRing);
    svc.answer();
    expect(svc.phase, FakeCallPhase.scheduled);
  });

  test('decline while ringing goes back to idle', () {
    svc.schedule(mom, onRing);
    timers.single.fire();
    svc.end();
    expect(svc.phase, FakeCallPhase.idle);
  });

  test('listeners hear every change', () {
    var n = 0;
    svc.addListener(() => n++);
    svc.schedule(mom, onRing); // 1
    timers.single.fire(); // 2
    svc.answer(); // 3
    svc.end(); // 4
    expect(n, 4);
  });
}
