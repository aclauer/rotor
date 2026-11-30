import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// Shows [child], with each playback error's message in a bar along the
/// bottom for [duration].
///
/// The bar looks like the title bar. A new error replaces the one shown.
/// Without a [PlaybackScope] above it, it only shows [child].
class PlaybackMessage extends StatefulWidget {
  const PlaybackMessage({
    required this.child,
    this.duration = defaultDuration,
    super.key,
  });

  /// How long a message shows, by default.
  static const Duration defaultDuration = Duration(seconds: 4);

  final Widget child;

  /// How long each message shows.
  final Duration duration;

  @override
  State<PlaybackMessage> createState() => _PlaybackMessageState();
}

class _PlaybackMessageState extends State<PlaybackMessage> {
  Playback? _playback;
  StreamSubscription<PlaybackError>? _errors;
  Timer? _timer;
  String? _message;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Playback? playback = PlaybackScope.maybeOf(context);
    if (playback != _playback) {
      _playback = playback;
      unawaited(_errors?.cancel());
      _errors = playback?.errors.listen(_show);
    }
  }

  void _show(PlaybackError error) {
    _timer?.cancel();
    _timer = Timer(widget.duration, () {
      if (mounted) {
        setState(() => _message = null);
      }
    });
    setState(() => _message = error.message);
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(_errors?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String? message = _message;
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        widget.child,
        if (message != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _MessageBar(message: message),
          ),
      ],
    );
  }
}

class _MessageBar extends StatelessWidget {
  const _MessageBar({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    return Semantics(
      liveRegion: true,
      container: true,
      child: SizedBox(
        height: theme.titleBarHeight,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: theme.titleBarGradient,
            border: Border(top: BorderSide(color: theme.titleBarDividerColor)),
          ),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                message,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textScaler: TextScaler.noScaling,
                style: theme.titleTextStyle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
