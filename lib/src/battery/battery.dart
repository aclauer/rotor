import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// The phone's battery at one moment.
@immutable
class BatteryReading {
  const BatteryReading({required this.level, this.charging = false});

  /// The charge, from 0 to 100 percent.
  final int level;

  /// Whether the phone is on its charger, charging or already full.
  final bool charging;

  @override
  bool operator ==(Object other) =>
      other is BatteryReading &&
      other.level == level &&
      other.charging == charging;

  @override
  int get hashCode => Object.hash(level, charging);

  @override
  String toString() => 'BatteryReading($level%${charging ? ', charging' : ''})';
}

/// Reads the phone's battery. The real one is `PluginBatterySource`; tests
/// use a fake.
abstract interface class BatterySource {
  /// The battery now, or null where the device reports none, such as the iOS
  /// Simulator. Never throws.
  Future<BatteryReading?> read();

  /// An event whenever the charger is plugged in or out, or the battery
  /// fills. The platforms don't announce level changes, so [BatteryMonitor]
  /// also reads the level on a timer.
  Stream<void> get changes;
}

/// The battery as the title bar shows it, kept up to date from a
/// [BatterySource].
///
/// It reads the source when started, on each of the source's [changes],
/// every [refreshInterval] while the app is visible, and when the app comes
/// back to the foreground.
/// Its value is null until the first reading, and while the source reports
/// no battery.
class BatteryMonitor extends ChangeNotifier
    implements ValueListenable<BatteryReading?> {
  BatteryMonitor(this.source, {this.refreshInterval = defaultRefreshInterval});

  /// How often the level is read between [BatterySource.changes].
  static const Duration defaultRefreshInterval = Duration(seconds: 60);

  final BatterySource source;
  final Duration refreshInterval;

  BatteryReading? _value;
  Timer? _timer;
  StreamSubscription<void>? _changes;
  AppLifecycleListener? _lifecycle;
  int _reads = 0;
  bool _started = false;
  bool _disposed = false;

  @override
  BatteryReading? get value => _value;

  /// Starts reading the battery. Call once.
  void start() {
    assert(!_started, 'BatteryMonitor.start was called twice');
    _started = true;
    _changes = source.changes.listen((_) => unawaited(refresh()));
    _startTimer();
    _lifecycle = AppLifecycleListener(
      // No reads while the app is hidden; the read on resume catches up.
      onHide: _stopTimer,
      onShow: _startTimer,
      onResume: () => unawaited(refresh()),
    );
    unawaited(refresh());
  }

  /// Whether the refresh timer is running: only while the app is visible.
  @visibleForTesting
  bool get isTimerRunning => _timer?.isActive ?? false;

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(refreshInterval, (_) => unawaited(refresh()));
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  /// Reads the battery now. A read that finishes after a newer one has
  /// started is dropped, so a slow answer can't replace a newer one.
  Future<void> refresh() async {
    final int read = ++_reads;
    final BatteryReading? reading = await source.read();
    if (_disposed || read != _reads || reading == _value) {
      return;
    }
    _value = reading;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    unawaited(_changes?.cancel());
    _lifecycle?.dispose();
    super.dispose();
  }
}

/// Provides the [BatteryMonitor] to the title bars below it.
class BatteryScope extends InheritedWidget {
  const BatteryScope({required this.battery, required super.child, super.key});

  final ValueListenable<BatteryReading?> battery;

  /// The closest battery above [context], or null where there's none, as in
  /// most tests.
  static ValueListenable<BatteryReading?>? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<BatteryScope>()?.battery;

  @override
  bool updateShouldNotify(BatteryScope oldWidget) =>
      battery != oldWidget.battery;
}
