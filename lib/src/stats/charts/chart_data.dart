import 'package:flutter/foundation.dart';

/// How a chart draws its bars.
enum ChartStyle {
  /// One labeled horizontal bar per row, longest first, like a ranking.
  bars,

  /// Vertical columns side by side, for counts over an ordered scale such
  /// as decades or months.
  columns,

  /// One bar split in two parts, for a share of a whole.
  split,
}

/// One bar of a chart.
@immutable
class ChartBar {
  const ChartBar({
    required this.label,
    required this.value,
    required this.valueLabel,
    this.shortLabel,
    this.spokenValue,
  });

  /// The name under or beside the bar, as read aloud.
  final String label;

  /// A shorter name drawn under a column in place of [label], such as
  /// "Mon" for "Monday, Dec 7", or null to draw [label].
  final String? shortLabel;

  /// The value as read aloud, when [valueLabel] is abbreviated, such as
  /// "2 hours 5 minutes" for "2h 5m", or null to read [valueLabel].
  final String? spokenValue;

  /// The name drawn for the bar: [shortLabel], or [label] without one.
  String get drawnLabel => shortLabel ?? label;

  /// The bar's size, compared with the chart's other bars. Never negative.
  final double value;

  /// The exact value, as shown and read aloud, such as "12" or "34%".
  final String valueLabel;

  @override
  bool operator ==(Object other) =>
      other is ChartBar &&
      other.label == label &&
      other.shortLabel == shortLabel &&
      other.spokenValue == spokenValue &&
      other.value == value &&
      other.valueLabel == valueLabel;

  @override
  int get hashCode =>
      Object.hash(label, shortLabel, spokenValue, value, valueLabel);

  @override
  String toString() => 'ChartBar($label, $valueLabel)';
}

/// What a chart shows: its bars, the highlighted one, and the caption that
/// gives the highlighted bar's exact value.
///
/// A chart without bars is empty, and shows its [caption] as a message in
/// place of the chart.
@immutable
class ChartData {
  ChartData({
    required this.style,
    required List<ChartBar> bars,
    required this.caption,
    this.highlight,
    this.scale,
    this.captionName,
    this.spokenCaption,
    this.labelEvery = 1,
  }) : bars = List<ChartBar>.unmodifiable(bars),
       assert(labelEvery >= 1, 'Every bar or fewer is labeled.'),
       assert(
         captionName == null || caption.startsWith(captionName),
         'The caption must start with its name.',
       ),
       assert(
         highlight == null || (highlight >= 0 && highlight < bars.length),
         'The highlight must be one of the bars.',
       );

  /// A chart with nothing to show, and [message] saying why.
  ChartData.empty(String message)
    : this(style: ChartStyle.bars, bars: const <ChartBar>[], caption: message);

  final ChartStyle style;
  final List<ChartBar> bars;

  /// The index of the bar drawn highlighted, which [caption] describes, or
  /// null for none.
  final int? highlight;

  /// The value of a full bar, such as 1 for shares of a whole, or null to
  /// draw the largest bar full.
  final double? scale;

  /// One line under the chart, such as "Mostly 2010s: 18 songs". For an
  /// empty chart, why it's empty.
  final String caption;

  /// A name the [caption] starts with, such as an album's, or null. The
  /// screen shortens it with an ellipsis when the caption doesn't fit, so
  /// the value after it always shows in full.
  final String? captionName;

  /// The [caption] as read aloud, when it abbreviates, such as "Longest:
  /// 2 hours 5 minutes" for "Longest: 2 h 5 min", or null to read
  /// [caption].
  final String? spokenCaption;

  /// In a [ChartStyle.columns] chart, how often a column is labeled: 1
  /// labels every column; a larger number labels the first column and
  /// every [labelEvery]th after it, and shows only the highlighted
  /// column's value, for columns too narrow for their own text. Screen
  /// readers read every bar either way.
  final int labelEvery;

  /// The [caption] after its [captionName], or all of it without one.
  String get captionValue => caption.substring(captionName?.length ?? 0);

  /// Whether there are no bars to draw.
  bool get isEmpty => bars.isEmpty;

  /// The value of a full bar: [scale], or the largest bar value, or 0
  /// without bars.
  double get maxValue =>
      scale ??
      bars.fold<double>(
        0,
        (double max, ChartBar bar) => bar.value > max ? bar.value : max,
      );

  /// What a screen reader reads for the chart: every bar's label and
  /// spoken value, then the caption.
  String get semanticsLabel {
    if (isEmpty) {
      return caption;
    }
    final String values = bars
        .map(
          (ChartBar bar) =>
              '${bar.label}: ${bar.spokenValue ?? bar.valueLabel}',
        )
        .join(', ');
    return '$values. ${spokenCaption ?? caption}';
  }
}

/// A chart's data at one moment: loading, loaded or failed.
@immutable
class ChartState {
  const ChartState._loading() : data = null, error = null;

  /// The data isn't loaded yet.
  static const ChartState loading = ChartState._loading();

  /// Loaded [data].
  const ChartState.ready(ChartData this.data) : error = null;

  /// Loading failed, with [error] as the message for the user.
  const ChartState.failed(String this.error) : data = null;

  /// The data, once loaded.
  final ChartData? data;

  /// Why loading failed, for the user, or null.
  final String? error;

  /// Whether the data is still loading.
  bool get isLoading => data == null && error == null;
}
