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
  });

  /// The name under or beside the bar.
  final String label;

  /// The bar's size, compared with the chart's other bars. Never negative.
  final double value;

  /// The exact value, as shown and read aloud, such as "12" or "34%".
  final String valueLabel;

  @override
  bool operator ==(Object other) =>
      other is ChartBar &&
      other.label == label &&
      other.value == value &&
      other.valueLabel == valueLabel;

  @override
  int get hashCode => Object.hash(label, value, valueLabel);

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
  }) : bars = List<ChartBar>.unmodifiable(bars),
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
  /// value, then the caption.
  String get semanticsLabel {
    if (isEmpty) {
      return caption;
    }
    final String values = bars
        .map((ChartBar bar) => '${bar.label}: ${bar.valueLabel}')
        .join(', ');
    return '$values. $caption';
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
