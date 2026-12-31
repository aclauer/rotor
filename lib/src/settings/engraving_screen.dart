import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/backlight.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/screens/screen_page.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// Settings → Engraving: two short lines typed with the keyboard, shown on
/// the back of the device (Settings → About → Serial).
///
/// Each line is a field in the search field's style, holding up to
/// [RotorSettings.engravingLineLength] characters, with how many it holds
/// on its right ([EngravingScreen.count]). Below the fields, a
/// hint says what the center button does ([EngravingScreen.hint]), unless
/// it does nothing or the phone's keyboard, with its own Next and Done, is
/// up. The
/// first field has the keyboard when the screen opens. Every change is
/// saved at once, on the phone only.
///
/// The wheel moves between the lines, with one tick. The center button and
/// the keyboard's Next go from the first line to the second; on the second,
/// they put the keyboard away. MENU goes back.
class EngravingScreen extends StatefulWidget {
  const EngravingScreen({super.key});

  /// The title bar's text.
  static const String title = 'Engraving';

  /// The placeholders of the lines.
  static const List<String> placeholders = <String>['Line 1', 'Line 2'];

  /// The key of each line's field, for tests.
  static Key fieldKey(int line) => Key('engraving-line-$line');

  /// The key of the hint below the fields, for tests.
  static const Key hintKey = Key('engraving-hint');

  /// How full a line is: its characters, a slash and the most it holds.
  static String count(String line) =>
      '${line.characters.length}/${RotorSettings.engravingLineLength}';

  /// How full a line is, as a screen reader hears it.
  static String spokenCount(String line) =>
      '${line.characters.length} of ${RotorSettings.engravingLineLength} '
      'characters';

  /// What the center button does on [line], from 0: go to the next line,
  /// or, on the last while [typing] in it, stop typing. Null when it does
  /// nothing.
  static String? hint(int line, {required bool typing}) =>
      line < RotorSettings.engravingLines - 1
      ? 'Center: next line'
      : typing
      ? 'Center: done'
      : null;

  /// Opens the screen.
  static void open(BuildContext context) =>
      unawaited(Navigator.of(context).push(EngravingRoute()));

  @override
  State<EngravingScreen> createState() => EngravingScreenState();
}

/// The route to the [EngravingScreen], with the same slide as every screen.
class EngravingRoute extends PageRouteBuilder<void> {
  EngravingRoute()
    : super(
        settings: const RouteSettings(name: EngravingScreen.title),
        transitionDuration: ScreenRoute.duration,
        reverseTransitionDuration: ScreenRoute.duration,
        pageBuilder: (
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
        ) => const EngravingScreen(),
        transitionsBuilder: ScreenRoute.slide,
      );
}

/// The state of an [EngravingScreen]. Public so tests can read it.
class EngravingScreenState extends State<EngravingScreen> {
  late final List<TextEditingController> _lines;
  final List<FocusNode> _focus = <FocusNode>[
    for (int i = 0; i < RotorSettings.engravingLines; i++)
      FocusNode(debugLabel: 'Engraving line ${i + 1}'),
  ];
  int _current = 0;
  RotorSettings? _settings;

  /// The line whose field is highlighted, from 0.
  int get currentLine => _current;

  @override
  void initState() {
    super.initState();
    _settings = RotorSettings.maybeRead(context);
    final List<String> saved =
        _settings?.engraving ??
        List<String>.filled(RotorSettings.engravingLines, '');
    _lines = <TextEditingController>[
      for (final String line in saved)
        TextEditingController(text: line)..addListener(_changed),
    ];
    for (int i = 0; i < _focus.length; i++) {
      _focus[i].addListener(() {
        // Losing the focus changes the hint too.
        setState(() {
          if (_focus[i].hasFocus) {
            _current = i;
          }
        });
      });
    }
  }

  @override
  void dispose() {
    for (final TextEditingController line in _lines) {
      line.dispose();
    }
    for (final FocusNode node in _focus) {
      node.dispose();
    }
    super.dispose();
  }

  void _changed() {
    Backlight.maybeOf(context)?.wake();
    _settings?.setEngraving(<String>[
      for (final TextEditingController line in _lines) line.text,
    ]);
  }

  void _focusLine(int line) {
    setState(() => _current = line);
    _focus[line].requestFocus();
  }

  bool _step(int direction) {
    final int line = (_current + direction).clamp(0, _lines.length - 1);
    if (line == _current) {
      return false;
    }
    _focusLine(line);
    return true;
  }

  void _advance() {
    if (_current < _lines.length - 1) {
      _focusLine(_current + 1);
    } else {
      _focus[_current].unfocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    // The phone's keyboard covers the wheel, and has its own Next and Done.
    final bool keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;
    final String? hint = keyboardUp
        ? null
        : EngravingScreen.hint(_current, typing: _focus[_current].hasFocus);
    return WheelInput(
      onStep: _step,
      onSelect: _advance,
      semanticsValue: WheelSemanticsValue(
        EngravingScreen.placeholders[_current],
        increased: EngravingScreen.placeholders[(_current + 1).clamp(0, 1)],
        decreased: EngravingScreen.placeholders[(_current - 1).clamp(0, 1)],
      ),
      child: ScreenPage(
        title: EngravingScreen.title,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (int i = 0; i < _lines.length; i++)
              EngravingField(
                key: EngravingScreen.fieldKey(i),
                controller: _lines[i],
                focusNode: _focus[i],
                placeholder: EngravingScreen.placeholders[i],
                autofocus: i == 0,
                isLast: i == _lines.length - 1,
                onTap: () => _focusLine(i),
                onSubmitted: (_) => _advance(),
              ),
            if (hint != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 0),
                child: Text(
                  hint,
                  key: EngravingScreen.hintKey,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: RotorTheme.of(context).listDetailTextStyle,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One line of the engraving: a rounded field in the style of the search
/// field, with its placeholder while empty.
class EngravingField extends StatelessWidget {
  const EngravingField({
    required this.controller,
    required this.focusNode,
    required this.placeholder,
    required this.autofocus,
    required this.isLast,
    required this.onTap,
    required this.onSubmitted,
    super.key,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String placeholder;
  final bool autofocus;

  /// Whether this is the last line, so the keyboard says Done, not Next.
  final bool isLast;
  final VoidCallback onTap;
  final ValueChanged<String> onSubmitted;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final Color textColor = theme.listTextStyle.color ?? theme.statusIconColor;
    final Color hintColor = theme.listDetailTextStyle.color ?? textColor;
    final double height = theme.listRowHeight;
    final Gradient selection = theme.selectionGradient;
    final Color selectionColor =
        (selection is LinearGradient ? selection.colors.first : hintColor)
            .withValues(alpha: 0.35);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
      child: MergeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ListenableBuilder(
            listenable: focusNode,
            builder: (BuildContext context, Widget? child) => Container(
              height: height,
              decoration: BoxDecoration(
                color: theme.screenBackground,
                // The line being typed has the text's color, the other the
                // placeholder's.
                border: Border.all(
                  color: focusNode.hasFocus ? textColor : hintColor,
                ),
                borderRadius: BorderRadius.circular(height / 2),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: child,
            ),
            child: Semantics(
              label: placeholder,
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: <Widget>[
                        ListenableBuilder(
                          listenable: controller,
                          builder: (BuildContext context, Widget? child) =>
                              controller.text.isEmpty
                              ? child!
                              : const SizedBox.shrink(),
                          child: ExcludeSemantics(
                            child: Text(
                              placeholder,
                              maxLines: 1,
                              textScaler: TextScaler.noScaling,
                              style: theme.listTextStyle.copyWith(
                                color: hintColor,
                              ),
                            ),
                          ),
                        ),
                        EditableText(
                          controller: controller,
                          focusNode: focusNode,
                          autofocus: autofocus,
                          style: theme.listTextStyle,
                          cursorColor: textColor,
                          backgroundCursorColor: hintColor,
                          selectionColor: selectionColor,
                          cursorWidth: 1.5,
                          maxLines: 1,
                          textScaler: TextScaler.noScaling,
                          keyboardType: TextInputType.text,
                          textInputAction: isLast
                              ? TextInputAction.done
                              : TextInputAction.next,
                          textCapitalization: TextCapitalization.sentences,
                          autocorrect: false,
                          enableSuggestions: false,
                          inputFormatters: <TextInputFormatter>[
                            LengthLimitingTextInputFormatter(
                              RotorSettings.engravingLineLength,
                            ),
                          ],
                          onSubmitted: onSubmitted,
                        ),
                      ],
                    ),
                  ),
                  // How full the line is, on the right, beside the text
                  // rather than under it.
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: ListenableBuilder(
                      listenable: controller,
                      builder: (BuildContext context, Widget? _) => Text(
                        EngravingScreen.count(controller.text),
                        semanticsLabel: EngravingScreen.spokenCount(
                          controller.text,
                        ),
                        maxLines: 1,
                        textScaler: TextScaler.noScaling,
                        style: theme.listDetailTextStyle,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
