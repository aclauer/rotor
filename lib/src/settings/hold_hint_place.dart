/// Where holding the center button opens options, and Rotor hints at it.
/// Each place has its own hint, as a user who knows it in one may not in the
/// other.
enum HoldHintPlace {
  /// The rows of lists and of Search.
  lists(key: 'hold_hint_lists'),

  /// The song on Now Playing.
  nowPlaying(key: 'hold_hint_now_playing');

  const HoldHintPlace({required this.key});

  /// How many times the hint ever shows in one place.
  static const int maxHints = 3;

  /// The key its hints are counted under.
  final String key;

  /// Every place's key, for opening the store.
  static Set<String> get keys => <String>{
    for (final HoldHintPlace place in values) place.key,
  };
}
