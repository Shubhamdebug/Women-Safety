import 'package:battery_plus/battery_plus.dart';

import 'battery_monitor.dart';

class PluginBatterySource implements BatterySource {
  PluginBatterySource({Battery? battery}) : _battery = battery ?? Battery();
  final Battery _battery;

  @override
  Future<int> level() => _battery.batteryLevel;

  @override
  Future<bool> isCharging() async {
    final state = await _battery.batteryState;
    return state == BatteryState.charging || state == BatteryState.full;
  }
}
