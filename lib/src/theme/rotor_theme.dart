import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Font families bundled with Rotor.
abstract final class RotorFonts {
  /// Source Sans 3, by Adobe, under the SIL Open Font License 1.1.
  static const String sourceSans3 = 'Source Sans 3';
}

/// Every color, gradient, font and size that makes up Rotor's look.
///
/// Widgets read their colors and text styles from a [RotorTheme] instead of
/// hard-coding them, so a new look is just another [RotorTheme] value.
/// Get the current theme with [RotorTheme.of].
@immutable
class RotorTheme with Diagnosticable {
  const RotorTheme({
    required this.backdropColor,
    required this.bodyGradient,
    required this.bodyBorderColor,
    required this.bodyBorderWidth,
    required this.bodyRadius,
    required this.bezelColor,
    required this.bezelRadius,
    required this.bezelWidth,
    required this.screenBorderColor,
    required this.screenBorderRadius,
    required this.screenBorderWidth,
    required this.screenBackground,
    required this.screenRadius,
    required this.titleBarGradient,
    required this.titleBarDividerColor,
    required this.titleBarHeight,
    required this.titleTextStyle,
    required this.titleHintTextStyle,
    required this.statusIconColor,
    required this.batteryFillColor,
    required this.listRowHeight,
    required this.listTextStyle,
    required this.listSelectedTextStyle,
    required this.listDetailTextStyle,
    required this.selectionGradient,
    required this.selectionForegroundColor,
    required this.nowPlayingTitleStyle,
    required this.nowPlayingArtistStyle,
    required this.nowPlayingAlbumStyle,
    required this.progressBarHeight,
    required this.progressBarRadius,
    required this.progressTrackColor,
    required this.progressTrackBorderColor,
    required this.progressFillGradient,
    required this.progressTimeTextStyle,
    required this.chartBarGradient,
    required this.clockTimeTextStyle,
    required this.clockDateTextStyle,
    required this.wheelGradient,
    required this.wheelBorderColor,
    required this.wheelBorderWidth,
    required this.wheelLabelStyle,
    required this.wheelIconColor,
    required this.centerButtonGradient,
    required this.centerButtonBorderColor,
  });

  /// The default look: a white body with a color screen.
  static const RotorTheme classic = RotorTheme(
    backdropColor: Color(0xFFF4F4F6),
    bodyGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[Color(0xFFFFFFFF), Color(0xFFE6E6E8)],
    ),
    bodyBorderColor: Color(0xFFC9C9CC),
    bodyBorderWidth: 1.5,
    bodyRadius: 34,
    bezelColor: Color(0xFFD8D8DB),
    bezelRadius: 7,
    bezelWidth: 4,
    screenBorderColor: Color(0xFF0D0D0D),
    screenBorderRadius: 5,
    screenBorderWidth: 1,
    screenBackground: Color(0xFFFFFFFF),
    screenRadius: 4,
    titleBarGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[Color(0xFFF4F4F6), Color(0xFFD9DBE0)],
    ),
    titleBarDividerColor: Color(0xFFE3E3E6),
    // 20 x textScale, rounded to whole points.
    titleBarHeight: 22,
    titleTextStyle: TextStyle(
      fontFamily: RotorFonts.sourceSans3,
      fontSize: 11.5 * textScale,
      fontWeight: FontWeight.w600,
      color: Color(0xFF111111),
    ),
    titleHintTextStyle: TextStyle(
      fontFamily: RotorFonts.sourceSans3,
      fontSize: 11.5 * textScale,
      fontWeight: FontWeight.w400,
      // Darker than detail text, as the title bar isn't white.
      color: Color(0xFF555558),
    ),
    statusIconColor: Color(0xFF111111),
    batteryFillColor: Color(0xFF4CC25A),
    // 22 x textScale, rounded to whole points.
    listRowHeight: 24,
    listTextStyle: TextStyle(
      fontFamily: RotorFonts.sourceSans3,
      fontSize: 12 * textScale,
      fontWeight: FontWeight.w400,
      color: Color(0xFF111111),
    ),
    listSelectedTextStyle: TextStyle(
      fontFamily: RotorFonts.sourceSans3,
      fontSize: 12 * textScale,
      fontWeight: FontWeight.w600,
      color: Color(0xFFFFFFFF),
    ),
    listDetailTextStyle: TextStyle(
      fontFamily: RotorFonts.sourceSans3,
      fontSize: 10.5 * textScale,
      fontWeight: FontWeight.w400,
      color: Color(0xFF6B6B6B),
    ),
    selectionGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[Color(0xFF5AA6F0), Color(0xFF1F6FD1)],
    ),
    selectionForegroundColor: Color(0xFFFFFFFF),
    nowPlayingTitleStyle: TextStyle(
      fontFamily: RotorFonts.sourceSans3,
      fontSize: 13 * textScale,
      fontWeight: FontWeight.w700,
      color: Color(0xFF111111),
    ),
    nowPlayingArtistStyle: TextStyle(
      fontFamily: RotorFonts.sourceSans3,
      fontSize: 11.5 * textScale,
      fontWeight: FontWeight.w400,
      color: Color(0xFF111111),
    ),
    nowPlayingAlbumStyle: TextStyle(
      fontFamily: RotorFonts.sourceSans3,
      fontSize: 11 * textScale,
      fontWeight: FontWeight.w400,
      color: Color(0xFF6B6B6B),
    ),
    progressBarHeight: 8,
    progressBarRadius: 2,
    progressTrackColor: Color(0xFFE3E3E6),
    progressTrackBorderColor: Color(0x666B6B6B),
    progressFillGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[Color(0xFF5AA6F0), Color(0xFF1F6FD1)],
    ),
    progressTimeTextStyle: TextStyle(
      fontFamily: RotorFonts.sourceSans3,
      fontSize: 10 * textScale,
      fontWeight: FontWeight.w400,
      color: Color(0xFF6B6B6B),
    ),
    chartBarGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[Color(0xFFB4B7BE), Color(0xFF8A8E97)],
    ),
    clockTimeTextStyle: TextStyle(
      fontFamily: RotorFonts.sourceSans3,
      fontSize: 44,
      fontWeight: FontWeight.w600,
      color: Color(0xFF111111),
      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
    ),
    clockDateTextStyle: TextStyle(
      fontFamily: RotorFonts.sourceSans3,
      fontSize: 13,
      fontWeight: FontWeight.w400,
      color: Color(0xFF6B6B6B),
    ),
    wheelGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[Color(0xFFF7F7F8), Color(0xFFE4E4E7)],
    ),
    wheelBorderColor: Color(0xFFCFCFD3),
    wheelBorderWidth: 1.5,
    wheelLabelStyle: TextStyle(
      fontFamily: RotorFonts.sourceSans3,
      fontSize: 13,
      fontWeight: FontWeight.w700,
      letterSpacing: 1,
      color: Color(0xFF9B9BA1),
    ),
    wheelIconColor: Color(0xFF9B9BA1),
    centerButtonGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[Color(0xFFFFFFFF), Color(0xFFECECEF)],
    ),
    centerButtonBorderColor: Color(0xFFCFCFD3),
  );

  /// How much bigger [classic]'s screen text is than the hardware's
  /// proportions, which read a little small on a phone.
  ///
  /// It grows the same things as [largeText]: the list and title bar text,
  /// the row and title bar heights, and the theme's Now Playing text. MENU,
  /// the wheel icons and the Clock keep their size.
  static const double textScale = 1.1;

  /// How much [largeText] scales the text, by default.
  ///
  /// Large Text is 1.3 times the hardware's proportions, so it scales
  /// [classic] by 1.3 / [textScale].
  static const double largeTextScale = 1.3 / textScale;

  /// A copy of this theme with bigger text on the screen, for the Large
  /// Text setting.
  ///
  /// The list rows, the title bar and the Now Playing text (title, artist,
  /// album and times) grow by [scale]. The row and title bar heights grow
  /// with them, rounded to whole points so the highlight and the bar keep
  /// crisp edges. Everything else stays: the wheel's MENU is printed on
  /// the hardware, and the Clock is already large.
  RotorTheme largeText({double scale = largeTextScale}) {
    TextStyle grow(TextStyle style) =>
        style.copyWith(fontSize: (style.fontSize ?? 14) * scale);
    return copyWith(
      titleBarHeight: (titleBarHeight * scale).roundToDouble(),
      titleTextStyle: grow(titleTextStyle),
      titleHintTextStyle: grow(titleHintTextStyle),
      listRowHeight: (listRowHeight * scale).roundToDouble(),
      listTextStyle: grow(listTextStyle),
      listSelectedTextStyle: grow(listSelectedTextStyle),
      listDetailTextStyle: grow(listDetailTextStyle),
      nowPlayingTitleStyle: grow(nowPlayingTitleStyle),
      nowPlayingArtistStyle: grow(nowPlayingArtistStyle),
      nowPlayingAlbumStyle: grow(nowPlayingAlbumStyle),
      progressTimeTextStyle: grow(progressTimeTextStyle),
    );
  }

  /// The theme from the closest [RotorThemeScope] above [context], or
  /// [RotorTheme.classic] if there is none.
  static RotorTheme of(BuildContext context) =>
      maybeOf(context) ?? RotorTheme.classic;

  /// The theme from the closest [RotorThemeScope] above [context], or null.
  static RotorTheme? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RotorThemeScope>()?.theme;

  // Body

  /// Behind the body, when the device is centered in a window wider than
  /// the layout allows, such as a tablet.
  final Color backdropColor;

  /// Fill of the device body.
  final Gradient bodyGradient;

  /// Outline of the device body.
  final Color bodyBorderColor;

  /// Width of the device body outline.
  final double bodyBorderWidth;

  /// Corner radius of the device body.
  final double bodyRadius;

  // Bezel and screen

  /// Frame around the screen.
  final Color bezelColor;

  /// Corner radius of the frame around the screen.
  final double bezelRadius;

  /// Width of the frame around the screen.
  final double bezelWidth;

  /// Thin dark border just inside the bezel.
  final Color screenBorderColor;

  /// Corner radius of the thin dark border just inside the bezel.
  final double screenBorderRadius;

  /// Width of the thin dark border just inside the bezel.
  final double screenBorderWidth;

  /// Background of the screen.
  final Color screenBackground;

  /// Corner radius of the screen.
  final double screenRadius;

  // Title bar

  /// Fill of the title bar at the top of the screen.
  final Gradient titleBarGradient;

  /// Line under the title bar.
  final Color titleBarDividerColor;

  /// Height of the title bar.
  final double titleBarHeight;

  /// Text of the screen title.
  final TextStyle titleTextStyle;

  /// Text of a hint in the title's place, lighter than a title.
  final TextStyle titleHintTextStyle;

  /// Play indicator and battery outline in the title bar.
  final Color statusIconColor;

  /// Charge level inside the battery icon.
  final Color batteryFillColor;

  // Lists

  /// Height of one menu row.
  final double listRowHeight;

  /// Text of an unselected menu row.
  final TextStyle listTextStyle;

  /// Text of the selected menu row.
  final TextStyle listSelectedTextStyle;

  /// Secondary text on the right of an unselected menu row, such as a count.
  final TextStyle listDetailTextStyle;

  // Selection

  /// Fill of the selected menu row.
  final Gradient selectionGradient;

  /// Detail text and chevron on the selected menu row.
  final Color selectionForegroundColor;

  // Now Playing

  /// Track name on the Now Playing screen.
  final TextStyle nowPlayingTitleStyle;

  /// Artist name on the Now Playing screen.
  final TextStyle nowPlayingArtistStyle;

  /// Album name on the Now Playing screen.
  final TextStyle nowPlayingAlbumStyle;

  // Progress bar

  /// Height of the progress bar.
  final double progressBarHeight;

  /// Corner radius of the progress bar.
  final double progressBarRadius;

  /// Unfilled part of the progress bar.
  final Color progressTrackColor;

  /// Outline of the progress bar.
  final Color progressTrackBorderColor;

  /// Filled part of the progress bar.
  final Gradient progressFillGradient;

  /// Elapsed and remaining time under the progress bar.
  final TextStyle progressTimeTextStyle;

  // Charts

  /// Fill of a chart bar that isn't highlighted. The highlighted bar uses
  /// [progressFillGradient], and every bar sits on the progress bar's track.
  final Gradient chartBarGradient;

  // Clock

  /// The time on the Clock screen. Its digits are all the same width, so
  /// the time doesn't shift as it changes.
  final TextStyle clockTimeTextStyle;

  /// The date under the time on the Clock screen.
  final TextStyle clockDateTextStyle;

  // Click wheel

  /// Fill of the click wheel.
  final Gradient wheelGradient;

  /// Outline of the click wheel.
  final Color wheelBorderColor;

  /// Width of the click wheel and center button outlines.
  final double wheelBorderWidth;

  /// Text labels on the wheel, such as MENU.
  final TextStyle wheelLabelStyle;

  /// Icons on the wheel: previous, next and play/pause.
  final Color wheelIconColor;

  // Center button

  /// Fill of the center button.
  final Gradient centerButtonGradient;

  /// Outline of the center button.
  final Color centerButtonBorderColor;

  /// A copy of this theme with the given values replaced.
  RotorTheme copyWith({
    Color? backdropColor,
    Gradient? bodyGradient,
    Color? bodyBorderColor,
    double? bodyBorderWidth,
    double? bodyRadius,
    Color? bezelColor,
    double? bezelRadius,
    double? bezelWidth,
    Color? screenBorderColor,
    double? screenBorderRadius,
    double? screenBorderWidth,
    Color? screenBackground,
    double? screenRadius,
    Gradient? titleBarGradient,
    Color? titleBarDividerColor,
    double? titleBarHeight,
    TextStyle? titleTextStyle,
    TextStyle? titleHintTextStyle,
    Color? statusIconColor,
    Color? batteryFillColor,
    double? listRowHeight,
    TextStyle? listTextStyle,
    TextStyle? listSelectedTextStyle,
    TextStyle? listDetailTextStyle,
    Gradient? selectionGradient,
    Color? selectionForegroundColor,
    TextStyle? nowPlayingTitleStyle,
    TextStyle? nowPlayingArtistStyle,
    TextStyle? nowPlayingAlbumStyle,
    double? progressBarHeight,
    double? progressBarRadius,
    Color? progressTrackColor,
    Color? progressTrackBorderColor,
    Gradient? progressFillGradient,
    TextStyle? progressTimeTextStyle,
    Gradient? chartBarGradient,
    TextStyle? clockTimeTextStyle,
    TextStyle? clockDateTextStyle,
    Gradient? wheelGradient,
    Color? wheelBorderColor,
    double? wheelBorderWidth,
    TextStyle? wheelLabelStyle,
    Color? wheelIconColor,
    Gradient? centerButtonGradient,
    Color? centerButtonBorderColor,
  }) {
    return RotorTheme(
      backdropColor: backdropColor ?? this.backdropColor,
      bodyGradient: bodyGradient ?? this.bodyGradient,
      bodyBorderColor: bodyBorderColor ?? this.bodyBorderColor,
      bodyBorderWidth: bodyBorderWidth ?? this.bodyBorderWidth,
      bodyRadius: bodyRadius ?? this.bodyRadius,
      bezelColor: bezelColor ?? this.bezelColor,
      bezelRadius: bezelRadius ?? this.bezelRadius,
      bezelWidth: bezelWidth ?? this.bezelWidth,
      screenBorderColor: screenBorderColor ?? this.screenBorderColor,
      screenBorderRadius: screenBorderRadius ?? this.screenBorderRadius,
      screenBorderWidth: screenBorderWidth ?? this.screenBorderWidth,
      screenBackground: screenBackground ?? this.screenBackground,
      screenRadius: screenRadius ?? this.screenRadius,
      titleBarGradient: titleBarGradient ?? this.titleBarGradient,
      titleBarDividerColor: titleBarDividerColor ?? this.titleBarDividerColor,
      titleBarHeight: titleBarHeight ?? this.titleBarHeight,
      titleTextStyle: titleTextStyle ?? this.titleTextStyle,
      titleHintTextStyle: titleHintTextStyle ?? this.titleHintTextStyle,
      statusIconColor: statusIconColor ?? this.statusIconColor,
      batteryFillColor: batteryFillColor ?? this.batteryFillColor,
      listRowHeight: listRowHeight ?? this.listRowHeight,
      listTextStyle: listTextStyle ?? this.listTextStyle,
      listSelectedTextStyle:
          listSelectedTextStyle ?? this.listSelectedTextStyle,
      listDetailTextStyle: listDetailTextStyle ?? this.listDetailTextStyle,
      selectionGradient: selectionGradient ?? this.selectionGradient,
      selectionForegroundColor:
          selectionForegroundColor ?? this.selectionForegroundColor,
      nowPlayingTitleStyle: nowPlayingTitleStyle ?? this.nowPlayingTitleStyle,
      nowPlayingArtistStyle:
          nowPlayingArtistStyle ?? this.nowPlayingArtistStyle,
      nowPlayingAlbumStyle: nowPlayingAlbumStyle ?? this.nowPlayingAlbumStyle,
      progressBarHeight: progressBarHeight ?? this.progressBarHeight,
      progressBarRadius: progressBarRadius ?? this.progressBarRadius,
      progressTrackColor: progressTrackColor ?? this.progressTrackColor,
      progressTrackBorderColor:
          progressTrackBorderColor ?? this.progressTrackBorderColor,
      progressFillGradient: progressFillGradient ?? this.progressFillGradient,
      progressTimeTextStyle:
          progressTimeTextStyle ?? this.progressTimeTextStyle,
      chartBarGradient: chartBarGradient ?? this.chartBarGradient,
      clockTimeTextStyle: clockTimeTextStyle ?? this.clockTimeTextStyle,
      clockDateTextStyle: clockDateTextStyle ?? this.clockDateTextStyle,
      wheelGradient: wheelGradient ?? this.wheelGradient,
      wheelBorderColor: wheelBorderColor ?? this.wheelBorderColor,
      wheelBorderWidth: wheelBorderWidth ?? this.wheelBorderWidth,
      wheelLabelStyle: wheelLabelStyle ?? this.wheelLabelStyle,
      wheelIconColor: wheelIconColor ?? this.wheelIconColor,
      centerButtonGradient: centerButtonGradient ?? this.centerButtonGradient,
      centerButtonBorderColor:
          centerButtonBorderColor ?? this.centerButtonBorderColor,
    );
  }

  Map<String, Object> get _props => <String, Object>{
    'backdropColor': backdropColor,
    'bodyGradient': bodyGradient,
    'bodyBorderColor': bodyBorderColor,
    'bodyBorderWidth': bodyBorderWidth,
    'bodyRadius': bodyRadius,
    'bezelColor': bezelColor,
    'bezelRadius': bezelRadius,
    'bezelWidth': bezelWidth,
    'screenBorderColor': screenBorderColor,
    'screenBorderRadius': screenBorderRadius,
    'screenBorderWidth': screenBorderWidth,
    'screenBackground': screenBackground,
    'screenRadius': screenRadius,
    'titleBarGradient': titleBarGradient,
    'titleBarDividerColor': titleBarDividerColor,
    'titleBarHeight': titleBarHeight,
    'titleTextStyle': titleTextStyle,
    'titleHintTextStyle': titleHintTextStyle,
    'statusIconColor': statusIconColor,
    'batteryFillColor': batteryFillColor,
    'listRowHeight': listRowHeight,
    'listTextStyle': listTextStyle,
    'listSelectedTextStyle': listSelectedTextStyle,
    'listDetailTextStyle': listDetailTextStyle,
    'selectionGradient': selectionGradient,
    'selectionForegroundColor': selectionForegroundColor,
    'nowPlayingTitleStyle': nowPlayingTitleStyle,
    'nowPlayingArtistStyle': nowPlayingArtistStyle,
    'nowPlayingAlbumStyle': nowPlayingAlbumStyle,
    'progressBarHeight': progressBarHeight,
    'progressBarRadius': progressBarRadius,
    'progressTrackColor': progressTrackColor,
    'progressTrackBorderColor': progressTrackBorderColor,
    'progressFillGradient': progressFillGradient,
    'progressTimeTextStyle': progressTimeTextStyle,
    'chartBarGradient': chartBarGradient,
    'clockTimeTextStyle': clockTimeTextStyle,
    'clockDateTextStyle': clockDateTextStyle,
    'wheelGradient': wheelGradient,
    'wheelBorderColor': wheelBorderColor,
    'wheelBorderWidth': wheelBorderWidth,
    'wheelLabelStyle': wheelLabelStyle,
    'wheelIconColor': wheelIconColor,
    'centerButtonGradient': centerButtonGradient,
    'centerButtonBorderColor': centerButtonBorderColor,
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! RotorTheme) {
      return false;
    }
    final Map<String, Object> mine = _props;
    final Map<String, Object> theirs = other._props;
    for (final String name in mine.keys) {
      if (mine[name] != theirs[name]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(_props.values);

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    for (final MapEntry<String, Object> prop in _props.entries) {
      properties.add(switch (prop.value) {
        final Color color => ColorProperty(prop.key, color),
        final double number => DoubleProperty(prop.key, number),
        final Object value => DiagnosticsProperty<Object>(prop.key, value),
      });
    }
  }
}

/// Provides a [RotorTheme] to the widgets below it.
///
/// Read it with [RotorTheme.of].
class RotorThemeScope extends InheritedWidget {
  const RotorThemeScope({required this.theme, required super.child, super.key});

  /// The theme for the widgets below this one.
  final RotorTheme theme;

  @override
  bool updateShouldNotify(RotorThemeScope oldWidget) =>
      theme != oldWidget.theme;
}
