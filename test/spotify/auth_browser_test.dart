import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rotor/src/spotify/auth_browser.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';

void main() {
  const MethodChannel channel = MethodChannel('flutter_web_auth_2');
  final Uri url = Uri.parse('https://accounts.spotify.com/authorize?x=1');
  late List<MethodCall> calls;

  void answer(Object? Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call);
          return handler(call);
        });
  }

  setUp(() => calls = <MethodCall>[]);

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test('returns the callback URL from the system session', () async {
    answer((_) => 'rotor://callback?code=c&state=s');
    final Uri result = await const SystemAuthBrowser().authenticate(
      url,
      callbackScheme: 'rotor',
    );
    expect(result, Uri.parse('rotor://callback?code=c&state=s'));
    final MethodCall call = calls.firstWhere(
      (MethodCall c) => c.method == 'authenticate',
    );
    final Map<Object?, Object?> args = call.arguments as Map<Object?, Object?>;
    expect(args['url'], url.toString());
    expect(args['callbackUrlScheme'], 'rotor');
  });

  test('maps CANCELED to SpotifyLoginCancelled', () async {
    answer((MethodCall call) {
      if (call.method == 'authenticate') {
        throw PlatformException(code: 'CANCELED');
      }
      return null;
    });
    await expectLater(
      const SystemAuthBrowser().authenticate(url, callbackScheme: 'rotor'),
      throwsA(isA<SpotifyLoginCancelled>()),
    );
  });

  test('maps other platform errors to SpotifyAuthFailed', () async {
    answer((MethodCall call) {
      if (call.method == 'authenticate') {
        throw PlatformException(code: 'EUNKNOWN');
      }
      return null;
    });
    await expectLater(
      const SystemAuthBrowser().authenticate(url, callbackScheme: 'rotor'),
      throwsA(
        isA<SpotifyAuthFailed>().having(
          (SpotifyAuthFailed e) => e.message,
          'message',
          contains('EUNKNOWN'),
        ),
      ),
    );
  });
}
