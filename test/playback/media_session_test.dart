import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/playback/web_player.dart';

void main() {
  test('the lock screen gets its times in seconds', () {
    final ProcessResult result;
    try {
      result = Process.runSync('node', <String>[
        'test/playback/media_session_checks.js',
        WebViewWebPlayer.frameScript,
      ]);
    } on ProcessException {
      if (Platform.environment['CI'] == 'true') {
        rethrow;
      }
      markTestSkipped('Needs Node.');
      return;
    }
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(result.stdout, contains('11 checks ran'));
  });
}
