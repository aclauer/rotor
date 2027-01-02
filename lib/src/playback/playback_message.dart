import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// Shows [child], with each playback error's message in a bar along the
/// bottom for [duration], and [connectingMessage] while Rotor connects to
/// Spotify.
///
/// The bar looks like the title bar. A new error replaces the one shown, and
/// an error shows over [connectingMessage]. Without a [PlaybackScope] above
/// it, it only shows [child].
class PlaybackMessage extends StatefulWidget {
  const PlaybackMessage({
    required this.child,
    this.duration = defaultDuration,
    super.key,
  });

  /// How long a message shows, by default.
  static const Duration defaultDuration = Duration(seconds: 4);

  /// Shown while connecting to Spotify.
  static const String connectingMessage = 'Connecting to Spotify…';

  final Widget child;

  /// How long each message shows.
  final Duration duration;

  /// Shows [message] in the bar above [context], as an error does.
  static void show(BuildContext context, String message) => context
      .findAncestorStateOfType<_PlaybackMessageState>()
      ?._showMessage(message);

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
      _playback?.state.removeListener(_stateChanged);
      _playback = playback;
      unawaited(_errors?.cancel());
      _errors = playback?.errors.listen(_show);
      playback?.state.addListener(_stateChanged);
    }
  }

  void _stateChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  bool get _connecting =>
      _playback?.state.value.connection == PlaybackConnection.connecting;

  void _show(PlaybackError error) => _showMessage(error.message);

  void _showMessage(String message) {
    _timer?.cancel();
    _timer = Timer(widget.duration, () {
      if (mounted) {
        setState(() => _message = null);
      }
    });
    setState(() => _message = message);
  }

  @override
  void dispose() {
    _playback?.state.removeListener(_stateChanged);
    _timer?.cancel();
    unawaited(_errors?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String? message =
        _message ?? (_connecting ? PlaybackMessage.connectingMessage : null);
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
