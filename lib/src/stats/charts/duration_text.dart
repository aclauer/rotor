/// How the Stats charts write a length of time, in one of three forms:
///
/// - [short], such as "3h 30m", only where the text sits under or above a
///   narrow column, where the long form doesn't fit.
/// - [long], such as "3 h 30 min", for every other drawn text, such as a
///   caption.
/// - [spoken], such as "3 hours 30 minutes", for screen readers, which
///   always get words in full.
abstract final class DurationText {
  /// [minutes] for a narrow column, such as "45m" or "2h 5m", or "0" for
  /// none.
  static String short(int minutes) {
    if (minutes == 0) {
      return '0';
    }
    if (minutes < 60) {
      return '${minutes}m';
    }
    final int rest = minutes % 60;
    return rest == 0 ? '${minutes ~/ 60}h' : '${minutes ~/ 60}h ${rest}m';
  }

  /// [minutes] for drawn text with room, such as "45 min" or "2 h 5 min".
  static String long(int minutes) {
    if (minutes < 60) {
      return '$minutes min';
    }
    final int rest = minutes % 60;
    return rest == 0 ? '${minutes ~/ 60} h' : '${minutes ~/ 60} h $rest min';
  }

  /// [minutes] as read aloud, such as "1 minute" or "2 hours 5 minutes".
  static String spoken(int minutes) {
    final int hours = minutes ~/ 60;
    final int rest = minutes % 60;
    if (hours == 0) {
      return count(rest, 'minute');
    }
    return rest == 0
        ? count(hours, 'hour')
        : '${count(hours, 'hour')} ${count(rest, 'minute')}';
  }

  /// [length] as minutes and seconds read aloud, such as "7 minutes 41
  /// seconds".
  static String spokenClock(Duration length) {
    final int seconds = length.inSeconds;
    final String minutes = count(seconds ~/ 60, 'minute');
    return seconds % 60 == 0
        ? minutes
        : '$minutes ${count(seconds % 60, 'second')}';
  }

  /// [value] with [unit], plural unless it's 1: "1 minute", "5 minutes".
  static String count(int value, String unit) =>
      value == 1 ? '1 $unit' : '$value ${unit}s';
}
