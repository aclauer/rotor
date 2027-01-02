import 'dart:ui' show lerpDouble;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/screens/side_slide.dart';

/// How the room of a screen is shared between the song and the panel.
@immutable
class SongRoom {
  const SongRoom({required this.art, required this.spare, required this.panel});

  /// The size of the cover.
  final double art;

  /// What is spread over the gaps around the song.
  final double spare;

  /// The height of the panel.
  final double panel;

  static SongRoom lerp(SongRoom a, SongRoom b, double t) => a == b
      ? a
      : SongRoom(
          art: lerpDouble(a.art, b.art, t)!,
          spare: lerpDouble(a.spare, b.spare, t)!,
          panel: lerpDouble(a.panel, b.panel, t)!,
        );

  @override
  bool operator ==(Object other) =>
      other is SongRoom &&
      other.art == art &&
      other.spare == spare &&
      other.panel == panel;

  @override
  int get hashCode => Object.hash(art, spare, panel);
}

/// Where everything is at one moment of a slide.
@immutable
class PanelPose {
  const PanelPose({
    required this.open,
    required this.place,
    required this.tab,
    required this.room,
  });

  /// How far the panel is open, from 0 to 1.
  final double open;

  /// The [PanelPage.place] in view. Between two, both are partly.
  final double place;

  /// The tab that is current, which can be between two as well.
  final double tab;

  final SongRoom room;

  static PanelPose lerp(PanelPose a, PanelPose b, double t) => PanelPose(
    open: lerpDouble(a.open, b.open, t)!,
    place: lerpDouble(a.place, b.place, t)!,
    tab: lerpDouble(a.tab, b.tab, t)!,
    room: SongRoom.lerp(a.room, b.room, t),
  );

  @override
  bool operator ==(Object other) =>
      other is PanelPose &&
      other.open == open &&
      other.place == place &&
      other.tab == tab &&
      other.room == room;

  @override
  int get hashCode => Object.hash(open, place, tab, room);
}

/// A panel that is in view, or was until the slide under way began.
class PanelPage<T> {
  PanelPage._(this.panel, this.place);

  final T panel;

  /// Its place from left to right. Each new page comes on the right of all
  /// others, also one that was shown before.
  final int place;

  /// The height it's laid out in. It doesn't follow the slide, so nothing in
  /// it is laid out again for each frame.
  double height = 0;

  /// The widget as last built while it was current, kept as it slides out.
  Widget? child;
}

/// Slides between the panels of a screen with the [SideSlide] of the screens.
///
/// [aim] says what shows from now on. The next panel comes in from the right as
/// the one before goes out to the left; the first rises from the bottom while
/// the song makes room, and closing goes the other way, as long and with the
/// same curve. A slide that is under
/// way goes on from where it is, so several changes in a row never queue.
///
/// Only the [current] panel is live. The others are there to be seen going.
class PanelSlide<T> {
  PanelSlide({required TickerProvider vsync, required this.onSettled})
    : _controller = AnimationController(
        vsync: vsync,
        duration: SideSlide.duration,
      ) {
    _controller.addStatusListener((AnimationStatus status) {
      if (status.isCompleted) {
        _pages.removeWhere((PanelPage<T> page) => page != _current);
        onSettled();
      }
    });
  }

  /// Called once a slide has ended and only the current panel is left.
  final VoidCallback onSettled;

  final AnimationController _controller;
  final List<PanelPage<T>> _pages = <PanelPage<T>>[];
  PanelPose? _from;
  PanelPose? _to;

  // How far the slide is. A new one for each, which stays at 0 until the frame
  // that began it is done: nothing may tell of a change as the screen builds.
  ProxyAnimation _progress = ProxyAnimation(kAlwaysCompleteAnimation);
  bool _isDisposed = false;

  /// Ticks while something moves. Read it again after each [aim].
  Animation<double> get animation => _progress;

  /// The panel shown, or null while closed.
  PanelPage<T>? get current => _current;
  PanelPage<T>? _current;

  /// The height of the panel shown, or of the last one.
  double get panelHeight => _current?.height ?? _to?.room.panel ?? 0;

  /// The panels to draw, from left to right.
  List<PanelPage<T>> get pages => _pages;

  /// Whether a slide is under way, or about to be.
  bool get isMoving => !_progress.isCompleted;

  /// How far the slide is, from 0 to 1, along its curve.
  double get progress => SideSlide.curve.transform(_progress.value);

  /// Where everything is now. Only after [aim].
  PanelPose get pose => PanelPose.lerp(_from!, _to!, progress);

  /// Moves [page] and what's in [child] along.
  Widget move(PanelPage<T> page, Widget child) => SideSlide.move(
    _progress,
    begin: page.place - _from!.place,
    end: page.place - _to!.place,
    child: child,
  );

  /// Shows [panel], called [tab] in the row of tabs, or closes when it's null.
  /// The song gets [room]. Without [animate], it's all there at once.
  ///
  /// Made to be called as the screen builds: the slide starts after the frame.
  void aim(
    T? panel, {
    required int tab,
    required SongRoom room,
    required bool animate,
  }) {
    final bool isFirst = _to == null;
    PanelPose from = isFirst
        ? PanelPose(open: 0, place: 0, tab: 0, room: room)
        : pose;
    PanelPose to = _to ?? from;
    if (panel == null) {
      _current = null;
      to = PanelPose(open: 0, place: to.place, tab: to.tab, room: room);
    } else {
      if (_current?.panel == panel) {
        if (tab != to.tab) {
          // Another tab came or went, and the names with it, at once.
          from = PanelPose(
            open: from.open,
            place: from.place,
            tab: tab.toDouble(),
            room: from.room,
          );
        }
      } else {
        // A panel can't be in two places.
        _pages.removeWhere((PanelPage<T> page) => page.panel == panel);
        if (from.open == 0) {
          _pages.clear();
          // Nothing of it shows yet, so it rises at its full height.
          from = PanelPose(
            open: 0,
            place: from.place,
            tab: from.tab,
            room: SongRoom(
              art: from.room.art,
              spare: from.room.spare,
              panel: room.panel,
            ),
          );
        }
        final int place = _pages.isEmpty ? 0 : _pages.last.place + 1;
        _pages.add(_current = PanelPage<T>._(panel, place));
        if (_pages.length == 1) {
          // Nothing to slide past.
          from = PanelPose(
            open: from.open,
            place: place.toDouble(),
            tab: tab.toDouble(),
            room: from.room,
          );
        }
      }
      _current!.height = room.panel;
      to = PanelPose(
        open: 1,
        place: _current!.place.toDouble(),
        tab: tab.toDouble(),
        room: room,
      );
    }
    if (to == _to) {
      return;
    }
    if (to == from && !isMoving) {
      _from = _to = to;
      return;
    }
    _to = to;
    if (isFirst || !animate) {
      _from = to;
      _pages.removeWhere((PanelPage<T> page) => page != _current);
      _progress = ProxyAnimation(kAlwaysCompleteAnimation);
      return;
    }
    _from = from;
    final ProxyAnimation progress = ProxyAnimation(kAlwaysDismissedAnimation);
    _progress = progress;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      // Another may have begun in the same frame.
      if (!_isDisposed && progress == _progress) {
        _controller.forward(from: 0);
        progress.parent = _controller;
      }
    });
  }

  void dispose() {
    _isDisposed = true;
    _controller.dispose();
  }
}
