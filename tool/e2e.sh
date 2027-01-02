#!/bin/sh
# Runs the end-to-end tests in their own simulator, "Rotor E2E", which it
# makes the first time.
#
#   tool/e2e.sh                      every journey
#   tool/e2e.sh --plain-name <text>  only the journeys with <text> in their name
#   tool/e2e.sh slow                 slow enough to watch; also with --plain-name
#   tool/e2e.sh play                 the app on the made-up Spotify, by hand
#
# Flutter reinstalls the app on the device it runs on, which erases the app's
# data there. So this picks the device itself and takes no other options.
# See docs/end-to-end-tests.md.
set -eu
cd "$(dirname "$0")/.."

name="Rotor E2E"

fail() {
  echo "$1" >&2
  exit 1
}

mode=test
pace=0
filter=
while [ $# -gt 0 ]; do
  case "$1" in
    play) mode=play ;;
    slow) pace=600 ;;
    --plain-name)
      [ $# -gt 1 ] && [ -n "$2" ] || fail "--plain-name needs a text."
      filter=$2
      shift
      ;;
    *) fail "Unknown option: $1. Use play, slow or --plain-name <text>." ;;
  esac
  shift
done
[ "$mode" = test ] || [ -z "$filter$([ "$pace" = 0 ] || echo slow)" ] ||
  fail "play takes no other options."

# The IDs of the simulators with this exact name in a `simctl list`.
devices() {
  xcrun simctl list devices "$1" |
    sed -n "s/^ *$name (\([0-9A-F]\{8\}-[0-9A-F-]\{27\}\)) .*/\1/p"
}

device=$(devices available)
if [ -z "$device" ]; then
  xcrun simctl create "$name" "iPhone 14 Pro Max" >/dev/null
  device=$(devices available)
fi
[ "$(echo "$device" | wc -l)" -eq 1 ] ||
  fail "More than one simulator is called \"$name\". Delete the extra ones."
xcrun simctl bootstatus "$device" -b >/dev/null
# A fresh simulator analyzes its sample photos on every core for a long time.
for service in mediaanalysisd mediaanalysisd.service; do
  xcrun simctl spawn "$device" launchctl bootout \
    "user/foreground/com.apple.$service" >/dev/null 2>&1 || true
done
[ -n "$device" ] && [ "$(devices booted)" = "$device" ] ||
  fail "The simulator \"$name\" isn't running."

if [ "$mode" = play ]; then
  exec flutter run --flavor dev -t integration_test/play_by_hand.dart \
    --dart-define=SPOTIFY_CLIENT_ID=made-up \
    --dart-define=E2E_SIMULATOR="$device" -d "$device"
fi
# Ends this simulator's web pages, and no others, each time a test asks, as
# iOS does to an app in the background.
# The same name every time, so the app doesn't have to be built again for it.
end_pages=/tmp/rotor-e2e-end-pages.$device
rm -f "$end_pages"
(
  while sleep 0.5; do
    [ -e "$end_pages" ] || continue
    rm -f "$end_pages"
    # They run under the simulator's own launchd, whose command has its ID.
    pgrep -f "launchd_sim .*$device" | while read -r launchd; do
      pgrep -P "$launchd" -f Extensions/WebContent | while read -r pid; do
        kill -9 "$pid" || true
      done
    done
  done
) &
watcher=$!
trap 'kill "$watcher" 2>/dev/null; rm -f "$end_pages"' EXIT
trap 'exit 1' INT TERM

set --
[ -z "$filter" ] || set -- --plain-name="$filter"
flutter test integration_test/rotor_journeys.dart --flavor dev \
  --reporter expanded "$@" \
  --dart-define=PACE_MS="$pace" \
  --dart-define=E2E_END_PAGES="$end_pages" \
  --dart-define=SPOTIFY_CLIENT_ID=made-up \
  --dart-define=E2E_SIMULATOR="$device" -d "$device"
