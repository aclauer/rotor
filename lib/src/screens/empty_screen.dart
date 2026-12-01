import 'package:flutter/widgets.dart';

import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/screens/screen_page.dart';

/// A screen with only a title bar, for menu items that don't do anything
/// yet.
///
/// The wheel has nothing to move here, so its steps don't tick.
class EmptyScreen extends StatelessWidget {
  const EmptyScreen({required this.spec, super.key});

  final EmptySpec spec;

  @override
  Widget build(BuildContext context) {
    return WheelInput(
      onStep: _ignoreStep,
      child: ScreenPage(title: spec.title, child: const SizedBox.expand()),
    );
  }

  static bool _ignoreStep(int direction) => false;
}
