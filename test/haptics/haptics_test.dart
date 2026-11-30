import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/haptics/haptics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SystemHaptics.tick plays a selection click', () async {
    final List<MethodCall> calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (
          MethodCall call,
        ) async {
          calls.add(call);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await const SystemHaptics().tick();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'HapticFeedback.vibrate');
    expect(calls.single.arguments, 'HapticFeedbackType.selectionClick');
  });
}
