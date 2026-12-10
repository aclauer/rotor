import 'dart:async';

import 'package:battery_plus/battery_plus.dart';

import 'package:rotor/src/battery/battery.dart';

/// Reads the phone's battery with the `battery_plus` plugin: on iOS,
/// `UIDevice.batteryLevel` and `batteryState`.
///
/// Where the platform reports no battery, such as the iOS Simulator (which
/// answers "unavailable") or a test without the plugin, [read] gives null.
class PluginBatterySource implements BatterySource {
  PluginBatterySource([Battery? battery]) : _battery = battery ?? Battery();

  final Battery _battery;

  @override
  Future<BatteryReading?> read() async {
    try {
      final int level = await _battery.batteryLevel;
      final BatteryState state = await _battery.batteryState;
      if (level < 0 || state == BatteryState.unknown) {
        return null;
      }
      return BatteryReading(
        level: level.clamp(0, 100),
        charging: switch (state) {
          BatteryState.charging ||
          BatteryState.full ||
          BatteryState.connectedNotCharging => true,
          BatteryState.discharging || BatteryState.unknown => false,
        },
      );
    } on Object {
      return null;
    }
  }

  @override
  Stream<void> get changes => _battery.onBatteryStateChanged
      .map<void>((_) {})
      // A platform that can't report the state sends an error; the timer
      // still reads the level.
      .handleError((Object _) {});
}
