import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart' as flutter_test;

/// How much fake time a test may take, so a timer that keeps coming back
/// can't run it forever.
const Duration _limit = Duration(hours: 1);

/// Defines a test whose [body] runs in fake time, through [runInFakeTime],
/// after what [setUpInFakeTime] registered.
///
/// A file that hides `test` from flutter_test and imports this one runs
/// every test in fake time.
void test(String description, FutureOr<void> Function() body) =>
    flutter_test.test(description, () {
      final List<void Function()> setUps = List<void Function()>.of(_setUps);
      return runInFakeTime(() {
        for (final void Function() setUp in setUps) {
          setUp();
        }
        return body();
      });
    });

final List<void Function()> _setUps = <void Function()>[];

/// Registers [body] to run before each [test] of the group, inside the
/// test's fake time.
///
/// For objects that listen to streams or start futures when they are made:
/// what they schedule runs in the zone they were made in, so objects made
/// outside the fake time would use real timers.
void setUpInFakeTime(void Function() body) {
  flutter_test.setUp(() {
    _setUps.add(body);
    flutter_test.addTearDown(() => _setUps.remove(body));
  });
}

/// Runs [body] in fake time, and completes once it has finished.
///
/// Time moves on only when nothing else is left to run, straight to the
/// next timer, so timers, [Future.delayed] and timeouts fire in the order
/// they are due, and no outcome depends on how fast the machine runs the
/// test. The `clock` of package:clock follows the fake time, and so does a
/// stopwatch made from it.
///
/// Fails if [body] waits for something that never happens.
Future<void> runInFakeTime(FutureOr<void> Function() body) async {
  final FakeAsync async = FakeAsync();
  bool done = false;
  Object? error;
  StackTrace? stack;
  async.run((_) {
    Future<void>.sync(body).then(
      (_) => done = true,
      onError: (Object thrown, StackTrace trace) {
        error = thrown;
        stack = trace;
        done = true;
      },
    );
  });
  // When each pending timer is due, in fake time.
  final Map<FakeTimer, Duration> due = <FakeTimer, Duration>{};
  while (true) {
    async.flushMicrotasks();
    if (done) {
      break;
    }
    // A future made outside the fake zone, such as one Dart keeps
    // completed for its own use, completes through the real event loop.
    await Future<void>.delayed(Duration.zero);
    if (done || async.microtaskCount > 0) {
      continue;
    }
    final List<FakeTimer> timers = async.pendingTimers;
    due.removeWhere((FakeTimer timer, _) => !timers.contains(timer));
    for (final FakeTimer timer in timers) {
      due.putIfAbsent(timer, () => async.elapsed + timer.duration);
    }
    if (due.isEmpty) {
      flutter_test.fail('The test waited for something that never happened');
    }
    if (async.elapsed > _limit) {
      flutter_test.fail('The test ran for more than $_limit of fake time');
    }
    final Duration next = due.values.reduce(
      (Duration a, Duration b) => a < b ? a : b,
    );
    async.elapse(next - async.elapsed);
    for (final MapEntry<FakeTimer, Duration> entry in due.entries) {
      if (entry.key.isPeriodic && entry.value <= async.elapsed) {
        due[entry.key] = entry.value + entry.key.duration;
      }
    }
  }
  if (error case final Object thrown) {
    Error.throwWithStackTrace(thrown, stack!);
  }
}
