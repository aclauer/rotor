import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Draws the frames the app asks for when the simulator doesn't, as when
/// nothing shows its screen, so waiting for a frame never hangs.
///
/// Started once in `main`, it also covers the time between two journeys,
/// where the test framework waits for frames itself.
class FrameKeeper {
  FrameKeeper._(this._binding);

  final WidgetsBinding _binding;
  final Stopwatch _sinceFrame = Stopwatch();
  bool _drawing = false;

  // Whether the last frame was drawn here, so the next is due sooner.
  bool _stalled = false;

  static const Duration _patience = Duration(seconds: 1);

  /// Keeps [binding] drawing until every journey is done.
  static void start(WidgetsBinding binding) => FrameKeeper._(binding)._start();

  void _start() {
    _sinceFrame.start();
    _binding.addPersistentFrameCallback((_) {
      _stalled = _drawing;
      _sinceFrame.reset();
    });
    final Timer timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (_binding.hasScheduledFrame &&
          _binding.schedulerPhase == SchedulerPhase.idle &&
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
      _binding.handleBeginFrame(
        _binding.currentSystemFrameTimeStamp + _sinceFrame.elapsed,
      );
      // At once, so no frame of the engine's can start in between.
      _binding.handleDrawFrame();
    } finally {
      _drawing = false;
    }
  }
}
