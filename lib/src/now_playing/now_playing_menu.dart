import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/settings/play_in_rotor.dart';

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

/// The newest selection of each [Playback], while it starts.
final Expando<_Start> _starting = Expando<_Start>();

class _Start {
  _Start(this.request, this.done);

  final PlayRequest request;
  final Future<void> done;

  /// Whether this and [other] shuffle the same context. Their fallback
  /// tracks are drawn anew for each press, so they may differ.
  bool shufflesLike(PlayRequest other) => switch ((request, other)) {
    (final PlayShuffled one, final PlayShuffled two) =>
      one.contextUri == two.contextUri,
    _ => false,
  };
}

/// Plays [request] on the [Playback] above [context], then opens Now
/// Playing over the screen at [context], or with [closesScreen] in its place,
/// as the hardware does after a selection.
///
/// It opens only if the play didn't fail, and only while that screen is
/// still the one on top, so a slow start doesn't open it over a screen the
/// user moved on to. When the play fails, the screen stays and the error
/// shows in the error bar. Without a [Playback], it does nothing.
///
/// A shuffle asked for again while it's still starting isn't started twice,
/// as it would begin again with another song: the second waits for the first.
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
  if (!await PlayInRotor.beforePlay(context, request)) {
    return;
  }
  bool failed = false;
  final StreamSubscription<PlaybackError> errors = playback.errors.listen(
    (_) => failed = true,
  );
  final _Start? last = _starting[playback];
  final _Start start;
  if (last != null && last.shufflesLike(request)) {
    start = last;
  } else {
    start = _Start(request, playback.play(request));
    _starting[playback] = start;
  }
  try {
    await start.done;
  } finally {
    if (identical(_starting[playback], start)) {
      _starting[playback] = null;
    }
    // Not awaited: the play has ended, and waiting for the cancel would
    // only delay opening the screen.
    unawaited(errors.cancel());
  }
  if (failed || !navigator.mounted || !(route?.isCurrent ?? true)) {
    return;
  }
  // What Spotify may not have reported yet, as the track or the context:
  // for a shuffle, any of its URIs, since a fallback or its queue may have
  // played. A track in a context was already checked to start.
  final Set<String> startingUris = switch (start.request) {
    PlayTrack(:final String uri) ||
    PlayContext(:final String uri) => <String>{uri},
    PlayTrackList(:final String trackUri) => <String>{trackUri},
    PlayShuffled(
      :final String contextUri,
      :final String? alternativeContextUri,
      :final String? fallbackTrackUri,
      :final ShuffleQueue? queue,
    ) =>
      <String>{
        contextUri,
        ?alternativeContextUri,
        ?fallbackTrackUri,
        ...?queue?.uris,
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
