import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:rotor/src/stats/charts/chart_data.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// Draws [data] in its [ChartData.style], in the look of the progress bar:
/// every bar sits on the progress bar's track, the highlighted one filled
/// like the progress bar and the rest with [RotorTheme.chartBarGradient].
///
/// Bars are sized to whole points, so their edges stay crisp. Only bars
/// are drawn here; the caption and any message are the screen's.
class ChartView extends StatelessWidget {
  const ChartView({required this.data, super.key});

  final ChartData data;

  @override
  Widget build(BuildContext context) => switch (data.style) {
    ChartStyle.bars => _BarsChart(data: data),
    ChartStyle.columns => _ColumnsChart(data: data),
    ChartStyle.split => _SplitChart(data: data),
  };
}

/// The fill of bar [index] of [data].
Gradient _fill(RotorTheme theme, ChartData data, int index) =>
    index == data.highlight
    ? theme.progressFillGradient
    : theme.chartBarGradient;

/// Text for labels and values on a chart.
TextStyle _labelStyle(RotorTheme theme) =>
    theme.listDetailTextStyle.copyWith(color: theme.listTextStyle.color);

/// [value] of [max] as a share from 0 to 1.
double _share(double value, double max) =>
    max <= 0 ? 0 : (value / max).clamp(0, 1).toDouble();

/// The track a bar fills, with the progress bar's outline.
BoxDecoration _track(RotorTheme theme) => BoxDecoration(
  color: theme.progressTrackColor,
  border: Border.all(color: theme.progressTrackBorderColor),
  borderRadius: BorderRadius.circular(theme.progressBarRadius),
);

/// A horizontal bar on its track, filled to [share] of its width.
class _HorizontalBar extends StatelessWidget {
  const _HorizontalBar({
    required this.share,
    required this.fill,
    required this.height,
  });

  final double share;
  final Gradient fill;
  final double height;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = (constraints.maxWidth * share).roundToDouble();
        return Container(
          height: height,
          decoration: _track(theme),
          alignment: Alignment.centerLeft,
          child: width <= 0
              ? null
              : Container(
                  width: width,
                  decoration: BoxDecoration(
                    gradient: fill,
                    borderRadius: BorderRadius.circular(
                      theme.progressBarRadius,
                    ),
                  ),
                ),
        );
      },
    );
  }
}

/// One row per bar: the label, the bar, then its value.
class _BarsChart extends StatelessWidget {
  const _BarsChart({required this.data});

  final ChartData data;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final TextStyle style = _labelStyle(theme);
    final double max = data.maxValue;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double rowHeight = math
            .min(theme.listRowHeight, constraints.maxHeight / data.bars.length)
            .floorToDouble();
        final double barHeight = math.min(
          theme.progressBarHeight + 2,
          (rowHeight * 0.6).floorToDouble(),
        );
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            for (int i = 0; i < data.bars.length; i++)
              SizedBox(
                height: rowHeight,
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: (constraints.maxWidth * 0.36).roundToDouble(),
                      child: Text(
                        data.bars[i].label,
                        style: i == data.highlight
                            ? style.copyWith(fontWeight: FontWeight.w600)
                            : style,
                        textScaler: TextScaler.noScaling,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: _HorizontalBar(
                        share: _share(data.bars[i].value, max),
                        fill: _fill(theme, data, i),
                        height: barHeight,
                      ),
                    ),
                    SizedBox(
                      width: 36,
                      child: Text(
                        data.bars[i].valueLabel,
                        style: style,
                        textAlign: TextAlign.right,
                        textScaler: TextScaler.noScaling,
                        maxLines: 1,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Columns side by side over a baseline, each with its value above and its
/// label below. Columns labeled only every [ChartData.labelEvery] show
/// only the highlighted column's value.
class _ColumnsChart extends StatelessWidget {
  const _ColumnsChart({required this.data});

  final ChartData data;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final TextStyle style = theme.progressTimeTextStyle;
    final double max = data.maxValue;
    final double labelHeight = (style.fontSize ?? 11) * 1.4;
    final bool sparse = data.labelEvery > 1;
    Widget label(String text, {bool strong = false}) => SizedBox(
      height: labelHeight,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          text,
          style: strong
              ? style.copyWith(
                  fontWeight: FontWeight.w600,
                  color: theme.listTextStyle.color,
                )
              : style,
          textScaler: TextScaler.noScaling,
          maxLines: 1,
        ),
      ),
    );
    return Column(
      children: <Widget>[
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: theme.progressTrackBorderColor),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (int i = 0; i < data.bars.length; i++)
                  Expanded(
                    child: LayoutBuilder(
                      builder: (BuildContext context, BoxConstraints box) {
                        final double room = math.max(
                          0,
                          box.maxHeight - labelHeight,
                        );
                        // Whole points, never taller than the room.
                        final double height = math.min(
                          room.floorToDouble(),
                          (room * _share(data.bars[i].value, max))
                              .roundToDouble(),
                        );
                        final double width = math.max(
                          2,
                          (box.maxWidth * 0.62).roundToDouble(),
                        );
                        return Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: <Widget>[
                            if (!sparse)
                              label(
                                data.bars[i].valueLabel,
                                strong: i == data.highlight,
                              )
                            else if (i == data.highlight)
                              // Wider than its column: it may reach over
                              // the neighbours, whose values aren't shown.
                              // At either end it grows inward, so it stays
                              // inside the chart.
                              SizedBox(
                                height: labelHeight,
                                child: OverflowBox(
                                  maxWidth: double.infinity,
                                  alignment: i == 0
                                      ? Alignment.centerLeft
                                      : i == data.bars.length - 1
                                      ? Alignment.centerRight
                                      : Alignment.center,
                                  child: label(
                                    data.bars[i].valueLabel,
                                    strong: true,
                                  ),
                                ),
                              )
                            else
                              SizedBox(height: labelHeight),
                            Container(
                              width: width,
                              height: height,
                              decoration: BoxDecoration(
                                gradient: _fill(theme, data, i),
                                border: Border.all(
                                  color: theme.progressTrackBorderColor,
                                ),
                                borderRadius: BorderRadius.vertical(
                                  top: Radius.circular(theme.progressBarRadius),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 2),
        Row(
          children: <Widget>[
            if (!sparse)
              for (int i = 0; i < data.bars.length; i++)
                Expanded(
                  child: label(
                    data.bars[i].drawnLabel,
                    strong: i == data.highlight,
                  ),
                )
            else
              // Each label starts at its column's left edge and has the
              // width of the columns up to the next label.
              for (int i = 0; i < data.bars.length; i += data.labelEvery)
                Expanded(
                  flex: math.min(data.labelEvery, data.bars.length - i),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: label(data.bars[i].drawnLabel),
                  ),
                ),
          ],
        ),
      ],
    );
  }
}

/// One thick bar split in two, with each part's label and value under its
/// end.
class _SplitChart extends StatelessWidget {
  const _SplitChart({required this.data});

  final ChartData data;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final TextStyle style = _labelStyle(theme);
    final ChartBar first = data.bars.first;
    final ChartBar second = data.bars.last;
    final double height = theme.progressBarHeight * 2;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final double total = first.value + second.value;
            final double width =
                (constraints.maxWidth * _share(first.value, total))
                    .roundToDouble();
            return Container(
              height: height,
              decoration: _track(theme),
              clipBehavior: Clip.antiAlias,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (width > 0)
                    Container(
                      width: width,
                      decoration: BoxDecoration(
                        gradient: _fill(theme, data, 0),
                      ),
                    ),
                  Expanded(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: total > 0 && second.value > 0
                            ? _fill(theme, data, 1)
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '${first.label} ${first.valueLabel}',
                style: style.copyWith(fontWeight: FontWeight.w600),
                textScaler: TextScaler.noScaling,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Expanded(
              child: Text(
                '${second.label} ${second.valueLabel}',
                style: style,
                textAlign: TextAlign.right,
                textScaler: TextScaler.noScaling,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
