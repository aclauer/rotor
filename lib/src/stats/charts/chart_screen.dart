import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/feedback/wheel_feedback.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/screens/screen_page.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/stats/charts/chart_data.dart';
import 'package:rotor/src/stats/charts/chart_source.dart';
import 'package:rotor/src/stats/charts/chart_views.dart';
import 'package:rotor/src/stats/charts/stats_charts.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// A Stats chart, full screen: the title bar with the chart's name, a line
/// with the period it covers and its place among the charts, the chart,
/// and a caption with the highlighted bar's exact value.
///
/// The wheel moves to the previous or next chart, with a tick; a step past
/// the first or last does nothing and doesn't tick. On a chart that
/// [StatsChart.usesRange], the center button moves to the next time range,
/// from 1 Year back to 4 Weeks, with a tick; the range stays as the wheel
/// moves between charts, and charts open on the last range chosen, kept in
/// the [RotorSettings] across launches. MENU goes back, to the Charts row
/// of the chart shown last.
///
/// The data loads from the [RotorSpotify] above the screen. Each chart and
/// range gets a new [ChartSource], and the old one is disposed; the lists
/// behind them stay cached. While loading it shows "Loading…", and a
/// failure or an empty chart shows its message in place of the chart.
class ChartScreen extends StatefulWidget {
  const ChartScreen({required this.spec, super.key});

  final ChartSpec spec;

  /// The key of the line with the period and the chart's place, for tests.
  static const Key spanKey = Key('chart-span');

  /// The key of the caption under the chart, for tests.
  static const Key captionKey = Key('chart-caption');

  /// The key of the message shown in place of the chart, for tests.
  static const Key messageKey = Key('chart-message');

  /// The time range charts open with: the last one chosen, kept in
  /// [settings], or 4 Weeks before one was chosen.
  static SpotifyTimeRange savedRange(RotorSettings? settings) {
    final String? saved = settings?.chartRange;
    for (final SpotifyTimeRange range in SpotifyTimeRange.values) {
      if (range.apiValue == saved) {
        return range;
      }
    }
    return SpotifyTimeRange.shortTerm;
  }

  /// The time range after [range]: 4 Weeks, 6 Months, 1 Year, then 4
  /// Weeks again.
  static SpotifyTimeRange nextRange(SpotifyTimeRange range) =>
      SpotifyTimeRange.values[(range.index + 1) %
          SpotifyTimeRange.values.length];

  @override
  State<ChartScreen> createState() => ChartScreenState();
}

/// The state of a [ChartScreen]. Public so tests can read the chart and
/// range shown.
class ChartScreenState extends State<ChartScreen> {
  late int _index = widget.spec.index;
  SpotifyTimeRange _range = SpotifyTimeRange.shortTerm;
  ChartSource? _source;

  /// The index of the chart shown, in [ChartSpec.charts].
  int get index => _index;

  /// The time range shown on charts that use one.
  SpotifyTimeRange get range => _range;

  StatsChart get _chart => widget.spec.charts[_index];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_source == null) {
      _range = ChartScreen.savedRange(RotorSettings.maybeRead(context));
      _source = _makeSource();
    }
  }

  @override
  void didUpdateWidget(ChartScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec != widget.spec) {
      _index = widget.spec.index;
      _replaceSource();
    }
  }

  @override
  void dispose() {
    _source?.dispose();
    super.dispose();
  }

  ChartSource _makeSource() {
    final RotorSpotify? spotify = SpotifyScope.maybeOf(context);
    if (spotify == null) {
      return ChartSource.failed(SpotifyMenus.noSpotifyMessage);
    }
    return _chart.source(spotify, _range);
  }

  void _replaceSource() {
    _source?.dispose();
    _source = _makeSource();
  }

  bool _step(int direction) {
    final int next = _index + direction;
    if (next < 0 || next >= widget.spec.charts.length) {
      return false;
    }
    setState(() {
      _index = next;
      _replaceSource();
    });
    // The list that opened the chart highlights the chart shown last.
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    if (route is ScreenRoute<int>) {
      route.result = next;
    }
    return true;
  }

  bool _adjust(int direction) => _step(direction.sign);

  void _select() {
    if (!_chart.usesRange) {
      return;
    }
    setState(() {
      _range = ChartScreen.nextRange(_range);
      _replaceSource();
    });
    RotorSettings.maybeRead(context)?.setChartRange(_range.apiValue);
    final WheelFeedback? feedback = WheelFeedback.maybeOf(context);
    if (feedback != null) {
      unawaited(feedback.tick());
    }
  }

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final List<StatsChart> charts = widget.spec.charts;
    final StatsChart chart = _chart;
    final String span = chart.spanFor(_range);
    return WheelInput(
      onStep: _step,
      onAdjust: _adjust,
      onSelect: _select,
      semanticsValue: WheelSemanticsValue(
        chart.title,
        increased: _index + 1 < charts.length ? charts[_index + 1].title : null,
        decreased: _index > 0 ? charts[_index - 1].title : null,
      ),
      child: ScreenPage(
        title: chart.title,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: ValueListenableBuilder<ChartState>(
            valueListenable: _source!,
            builder: (BuildContext context, ChartState state, Widget? _) {
              final ChartData? data = state.data;
              final String? message =
                  state.error ??
                  (state.isLoading
                      ? ListScreen.loadingMessage
                      : data!.isEmpty
                      ? data.caption
                      : null);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // The chart's label below already reads the period.
                  ExcludeSemantics(
                    child: SizedBox(
                      key: ChartScreen.spanKey,
                      height: theme.listRowHeight,
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              span,
                              style: theme.listDetailTextStyle,
                              textScaler: TextScaler.noScaling,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            '${_index + 1} of ${charts.length}',
                            style: theme.listDetailTextStyle,
                            textScaler: TextScaler.noScaling,
                            maxLines: 1,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Semantics(
                      container: true,
                      label: message == null
                          ? '${chart.title}, $span. ${data!.semanticsLabel}'
                          : '${chart.title}, $span. $message',
                      child: ExcludeSemantics(
                        child: message != null
                            ? Center(
                                child: Text(
                                  message,
                                  key: ChartScreen.messageKey,
                                  textAlign: TextAlign.center,
                                  style: theme.listDetailTextStyle,
                                  textScaler: TextScaler.noScaling,
                                ),
                              )
                            : Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                child: ChartView(data: data!),
                              ),
                      ),
                    ),
                  ),
                  // The chart's label above already reads the caption.
                  ExcludeSemantics(
                    child: SizedBox(
                      height: theme.listRowHeight,
                      child: message != null
                          ? null
                          : Center(
                              key: ChartScreen.captionKey,
                              child: _Caption(data: data!),
                            ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The caption under a chart, on one line. A [ChartData.captionName] that
/// doesn't fit ends with an ellipsis, so the value after it shows in full;
/// a caption without one shrinks to fit.
class _Caption extends StatelessWidget {
  const _Caption({required this.data});

  final ChartData data;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final TextStyle style = theme.listTextStyle.copyWith(
      fontWeight: FontWeight.w600,
    );
    Text text(String value) => Text(
      value,
      style: style,
      textScaler: TextScaler.noScaling,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final String? name = data.captionName;
    if (name == null) {
      return FittedBox(fit: BoxFit.scaleDown, child: text(data.caption));
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Flexible(child: text(name)),
        text(data.captionValue),
      ],
    );
  }
}
