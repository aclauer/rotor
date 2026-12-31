import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Draws the frames the app asks for when the simulator doesn't, as when
/// nothing shows its screen, so waiting for a frame never hangs.
///
/// Started once in `main`, it also covers the time between two journeys,
/// where the test framework waits for frames itself.
///
/// It prints when it steps in, and at the end how often it did, so that a run
/// that passed still shows a drawing problem.
class FrameKeeper {
  FrameKeeper._(this._binding);

  final WidgetsBinding _binding;
  final Stopwatch _sinceFrame = Stopwatch();

  // How long a frame asked for hasn't come. An app at rest asks for none.
  final Stopwatch _overdue = Stopwatch();
  bool _drawing = false;

  // Whether the last frame was drawn here, so the next is due sooner.
  bool _stalled = false;

  // How often the frames stopped, and how many were drawn here.
  int _stalls = 0;
  int _drawn = 0;

  static const Duration _patience = Duration(seconds: 1);

  /// Keeps [binding] drawing until every journey is done.
  static void start(WidgetsBinding binding) => FrameKeeper._(binding)._start();

  void _start() {
    _sinceFrame.start();
    _binding.addPersistentFrameCallback((_) {
      _stalled = _drawing;
      _sinceFrame.reset();
      _overdue.reset();
    });
    final Timer timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!_binding.hasScheduledFrame) {
        _overdue
          ..stop()
          ..reset();
        return;
      }
      _overdue.start();
      if (_binding.schedulerPhase == SchedulerPhase.idle &&
          (_stalled || _overdue.elapsed > _patience)) {
        _draw();
      }
    });
    tearDownAll(() {
      timer.cancel();
      debugPrint(
        'Frame keeper: drew $_drawn frames, after $_stalls stalls of the '
        'simulator.',
      );
    });
  }

  void _draw() {
    if (!_stalled) {
      _stalls++;
      debugPrint(
        'Frame keeper: a frame is ${_overdue.elapsedMilliseconds} ms late, '
        'so it draws them now.',
      );
    }
    _drawn++;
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
