import 'dart:async';

import 'package:rotor/src/battery/battery.dart';

/// A [BatterySource] whose battery the test sets.
class FakeBatterySource implements BatterySource {
  FakeBatterySource([this.reading]);

  /// What [read] answers: null for no battery.
  BatteryReading? reading;

  /// How many times the battery was read.
  int reads = 0;

  /// Holds back [read]'s answers until completed, if set.
  Completer<void>? gate;

  final StreamController<void> _changes = StreamController<void>.broadcast();

  /// Sends a change, as when the charger is plugged in.
  void announceChange() => _changes.add(null);

  @override
  Future<BatteryReading?> read() async {
    reads++;
    final BatteryReading? answer = reading;
    await gate?.future;
    return answer;
  }

  @override
  Stream<void> get changes => _changes.stream;
}
