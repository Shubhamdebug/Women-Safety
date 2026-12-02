import 'package:flutter_test/flutter_test.dart';
import 'package:wsa_app/features/safety_device/domain/safety_config.dart';
import 'package:wsa_app/services/battery_monitor.dart';
import 'package:wsa_app/services/battery_prealert_policy.dart';

class FakeBattery implements BatterySource {
  int current = 100;
  bool charging = false;
  bool unreadable = false;

  @override
  Future<int> level() async {
    if (unreadable) throw StateError('no battery here');
    return current;
  }

  @override
  Future<bool> isCharging() async => charging;
}

void main() {
  BatteryPreAlertPolicy policy() =>
      BatteryPreAlertPolicy.fromConfig(const SafetyConfig());

  group('policy', () {
    test('fires once at the threshold, not again while still low', () {
      final p = policy();
      expect(p.shouldFire(level: 16, charging: false), isFalse);
      expect(p.shouldFire(level: 15, charging: false), isTrue);
      expect(p.shouldFire(level: 14, charging: false), isFalse);
      expect(p.shouldFire(level: 5, charging: false), isFalse);
    });

    test('stays quiet between 16 and 20, re-arms only above 20', () {
      final p = policy();
      expect(p.shouldFire(level: 10, charging: false), isTrue);
      expect(p.shouldFire(level: 20, charging: false), isFalse); // not above 20
      expect(p.shouldFire(level: 12, charging: false), isFalse); // same episode
      expect(p.shouldFire(level: 21, charging: false), isFalse);
      expect(p.shouldFire(level: 15, charging: false), isTrue); // new episode
    });

    test('does not fire while charging, and fires after unplugging', () {
      final p = policy();
      expect(p.shouldFire(level: 10, charging: true), isFalse);
      expect(p.shouldFire(level: 10, charging: false), isTrue);
    });

    test('markFailed lets the next check try again', () {
      final p = policy();
      expect(p.shouldFire(level: 12, charging: false), isTrue);
      p.markFailed();
      expect(p.shouldFire(level: 12, charging: false), isTrue);
    });

    test('ignores impossible levels', () {
      final p = policy();
      expect(p.shouldFire(level: -1, charging: false), isFalse);
      expect(p.shouldFire(level: 101, charging: false), isFalse);
      expect(p.armed, isTrue);
    });
  });

  group('monitor', () {
    test('sends once per episode and a new id for the next episode', () async {
      final battery = FakeBattery()..current = 14;
      final calls = <String>[];
      var n = 0;
      final monitor = BatteryMonitor(
        source: battery,
        newId: () => 'id-${++n}',
        onLow: (id, level) async {
          calls.add('$id@$level');
          return true;
        },
      );
      await monitor.check();
      await monitor.check();
      expect(calls, ['id-1@14']);
      battery.current = 40;
      await monitor.check();
      battery.current = 13;
      await monitor.check();
      expect(calls, ['id-1@14', 'id-2@13']);
    });

    test('a failed send is retried with the same id', () async {
      final battery = FakeBattery()..current = 12;
      final ids = <String>[];
      var succeed = false;
      var n = 0;
      final monitor = BatteryMonitor(
        source: battery,
        newId: () => 'id-${++n}',
        onLow: (id, level) async {
          ids.add(id);
          return succeed;
        },
      );
      await monitor.check();
      await monitor.check();
      succeed = true;
      await monitor.check();
      await monitor.check(); // delivered: no more calls this episode
      expect(ids, ['id-1', 'id-1', 'id-1']);
    });

    test('a throwing handler counts as failed, and an unreadable battery is ignored', () async {
      final battery = FakeBattery()..current = 12;
      var calls = 0;
      final monitor = BatteryMonitor(
        source: battery,
        onLow: (id, level) async {
          calls++;
          throw StateError('network down');
        },
      );
      await monitor.check();
      await monitor.check();
      expect(calls, 2); // tried again, nothing crashed
      battery.unreadable = true;
      await monitor.check();
      expect(calls, 2);
    });

    test('does not fire while charging', () async {
      final battery = FakeBattery()
        ..current = 9
        ..charging = true;
      var calls = 0;
      final monitor = BatteryMonitor(
        source: battery,
        onLow: (id, level) async {
          calls++;
          return true;
        },
      );
      await monitor.check();
      expect(calls, 0);
    });
  });
}
