import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'fake_platform.dart';

/// The binding every journey runs on.
///
/// It draws the frames the simulator leaves out, for the whole run, and
/// lets an app that ended stop hearing from the system.
class JourneyBinding extends IntegrationTestWidgetsFlutterBinding {
  /// Makes the binding. Call once, first thing in `main`.
  JourneyBinding() {
    // The app draws and moves on by itself, as it does for a person.
    framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
    _keepDrawing();
  }

  static JourneyBinding get instance =>
      WidgetsBinding.instance as JourneyBinding;

  // ---- Frames ----

  final Stopwatch _sinceFrame = Stopwatch();
  bool _drawing = false;

  // Whether the last frame was drawn here, so the next is due sooner.
  bool _stalled = false;

  static const Duration _patience = Duration(seconds: 1);

  /// Draws the frames asked for when the simulator doesn't, as when nothing
  /// shows its screen, so waiting for a frame never hangs. It runs between
  /// the journeys too, where the test framework waits for frames itself.
  void _keepDrawing() {
    _sinceFrame.start();
    addPersistentFrameCallback((_) {
      _stalled = _drawing;
      _sinceFrame.reset();
    });
    final Timer timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (hasScheduledFrame &&
          schedulerPhase == SchedulerPhase.idle &&
          (_stalled || _sinceFrame.elapsed > _patience)) {
        _draw();
      }
    });
    tearDownAll(timer.cancel);
  }

  void _draw() {
    _drawing = true;
    try {
      // Time moves on by as much as really passed, so animations finish.
      handleBeginFrame(currentSystemFrameTimeStamp + _sinceFrame.elapsed);
      // At once, so no frame of the engine's can start in between.
      handleDrawFrame();
    } finally {
      _drawing = false;
    }
  }

  // ---- Apps that ended ----

  final Set<WidgetsBindingObserver> _appObservers = <WidgetsBindingObserver>{};

  @override
  void addObserver(WidgetsBindingObserver observer) {
    if (FakeSpotifyHost.isInApp) {
      _appObservers.add(observer);
    }
    super.addObserver(observer);
  }

  @override
  bool removeObserver(WidgetsBindingObserver observer) {
    _appObservers.remove(observer);
    return super.removeObserver(observer);
  }

  /// Stops telling the app launched last about the system, such as going to
  /// the background. Its objects stay in memory, and would still act on it.
  void forgetApp() {
    _appObservers.toList().forEach(removeObserver);
  }
}
