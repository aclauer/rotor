#!/bin/sh
# Runs the end-to-end tests in their own simulator, which it makes the first
# time. Extra arguments go to `flutter test`, such as --plain-name shuffle.
# With "play" first, opens the app on the made-up Spotify to use by hand.
# See docs/end-to-end-tests.md.
set -eu
cd "$(dirname "$0")/.."

name="Rotor E2E"
find_device() {
  xcrun simctl list devices available |
    sed -n "s/^ *$name (\([0-9A-F-]*\)).*/\1/p" | head -1
}
device=$(find_device)
if [ -z "$device" ]; then
  xcrun simctl create "$name" "iPhone 14 Pro Max" >/dev/null
  device=$(find_device)
fi
xcrun simctl bootstatus "$device" -b >/dev/null

if [ "${1:-}" = play ]; then
  shift
  exec flutter run -d "$device" -t integration_test/play_by_hand.dart \
    --dart-define=SPOTIFY_CLIENT_ID=made-up \
    --dart-define=E2E_SIMULATOR="$device" "$@"
fi
exec flutter test integration_test/rotor_test.dart -d "$device" \
  --dart-define=SPOTIFY_CLIENT_ID=made-up \
  --dart-define=E2E_SIMULATOR="$device" "$@"
