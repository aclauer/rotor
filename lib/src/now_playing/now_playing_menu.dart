import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/screens/screen_route.dart';

/// Fixed rows where a row that opens Now Playing ([NowPlayingSpec]) shows
/// only while Spotify has a track loaded, playing or paused. Hidden rows are
/// left out, as in [StaticListSource].
///
/// It follows [playback]'s state, and without a [Playback] the Now Playing
/// row never shows.
class NowPlayingGateSource extends ValueNotifier<ListRows>
    implements ListSource {
  NowPlayingGateSource(List<ListItem> items, this.playback)
    : _items = List<ListItem>.unmodifiable(
        items.where((ListItem item) => !item.hidden),
      ),
      super(const ListRows()) {
    _showing = _hasTrack;
    value = _rows();
    playback?.state.addListener(_changed);
  }

  final List<ListItem> _items;

  /// The playback whose state decides whether Now Playing shows.
  final Playback? playback;

  late bool _showing;

  bool get _hasTrack => playback?.state.value.player?.hasTrack ?? false;

  ListRows _rows() => ListRows(
    items: List<ListItem>.unmodifiable(
      _items.where(
        (ListItem item) => _showing || item.opens is! NowPlayingSpec,
      ),
    ),
  );

  void _changed() {
    final bool showing = _hasTrack;
    if (showing != _showing) {
      _showing = showing;
      value = _rows();
    }
  }

  @override
  void request(int count) {}

  @override
  void dispose() {
    playback?.state.removeListener(_changed);
    super.dispose();
  }
}

/// Plays [request] on the [Playback] above [context], then opens Now
/// Playing over the screen at [context], or with [closesScreen] in its place,
/// as the hardware does after a selection.
///
/// It opens only if the play didn't fail, and only while that screen is
/// still the one on top, so a slow start doesn't open it over a screen the
/// user moved on to. When the play fails, the screen stays and the error
/// shows in the error bar. Without a [Playback], it does nothing.
Future<void> playAndOpenNowPlaying(
  BuildContext context,
  PlayRequest request, {
  bool closesScreen = false,
}) async {
  final Playback? playback = PlaybackScope.maybeOf(context);
  if (playback == null) {
    return;
  }
  final NavigatorState navigator = Navigator.of(context);
  final ModalRoute<Object?>? route = ModalRoute.of(context);
  bool failed = false;
  final StreamSubscription<PlaybackError> errors = playback.errors.listen(
    (_) => failed = true,
  );
  try {
    await playback.play(request);
  } finally {
    // Not awaited: the play has ended, and waiting for the cancel would
    // only delay opening the screen.
    unawaited(errors.cancel());
  }
  if (failed || !navigator.mounted || !(route?.isCurrent ?? true)) {
    return;
  }
  // What Spotify may not have reported yet, as the track or the context:
  // for a shuffle, any of its URIs, since a fallback may have played. A
  // track in a context was already checked to start.
  final Set<String> startingUris = switch (request) {
    PlayTrack(:final String uri) ||
    PlayContext(:final String uri) => <String>{uri},
    PlayTrackList(:final String trackUri) => <String>{trackUri},
    PlayShuffled() => <String>{
      request.contextUri,
      ?request.alternativeContextUri,
      ?request.fallbackTrackUri,
    },
    PlayInContext() => const <String>{},
  };
  final Route<void> nowPlaying = ScreenRoute<void>(
    NowPlayingSpec(startingUris: startingUris),
  );
  unawaited(
    closesScreen
        ? navigator.pushReplacement(nowPlaying)
        : navigator.push(nowPlaying),
  );
}
