# End-to-end tests

`integration_test/` runs the real app in the iOS Simulator against a made-up Spotify, so playback can be tested where the Spotify app can't be installed.

```sh
tool/e2e.sh                         # every journey
tool/e2e.sh --plain-name shuffle    # only the ones with "shuffle" in the name
tool/e2e.sh --plain-name 'Play in Rotor'         # playing in Rotor itself
tool/e2e.sh --plain-name "web player's page"     # the real web view, see below
tool/e2e.sh slow                    # slow enough to watch
tool/e2e.sh play                    # the app on the made-up Spotify, to use by hand
```

**Always use the script.** Flutter installs the app over the one on the device it runs on, and `flutter test` uninstalls it at the end, which erases the app's login, settings and history there. So never run `flutter test` or `flutter run` on `integration_test/` directly: with a phone connected, it may pick the phone. The script makes a simulator called "Rotor E2E" the first time, boots it and runs only there. It takes no device, flavor or define options.

The journeys are in `rotor_journeys.dart`, which also runs those in `play_in_rotor_journeys.dart` and the checks in `web_player_page.dart`. Its name doesn't end in `_test.dart` on purpose, so `flutter test integration_test` doesn't find it: it runs the unit tests in `test/` instead, which need no device and install nothing. Name any new file there the same way. Naming the file itself, as in `flutter test integration_test/rotor_journeys.dart`, still installs the app.

As a second guard, the tests fail at their start on any other device, but by then the app there has already been replaced.

The tests need no Spotify account or Client ID. CI doesn't run them; it only analyzes them. A journey marked `skip` shows a known gap, with the reason above it.

## What is real and what isn't

The app starts through `lib/main.dart`, unchanged, and nothing in `lib/` knows about the tests. Only what leaves the app is replaced (`support/fake_platform.dart`):

| Replaced | By |
|---|---|
| HTTP requests (`http.runWithClient`) | `FakeSpotifyClient`: the Web API, the token endpoint, the cover images, and ListenBrainz, which knows no songs unless `knowsSimilarSongs` is set; and `FakeLrclib`, the lyrics service |
| The Spotify bridge (`rotor/spotify_remote`) | `FakeSpotify.handleRemote`: the Spotify app |
| The login page (`flutter_web_auth_2`) | a user who always agrees |
| The web player's bridge (`rotor/web_player`) | `FakeWebPage`: the page and Spotify's SDK in it, as a device of its own |
| The Live Activity and the background keepalive, in the tests only | a record of what they were sent |

All sides of Spotify share one `FakePlayer` and one `FakeCatalog`. In the player, the position moves with real time, a song that ends starts the next one, episodes remember where they stopped, and changes can come from outside the app. A test can also close Spotify, drop the connection, take the network away, slow it down (`latency`) or refuse a request (`failNext`). Every name in the catalog is invented, and the covers are drawn from the item's ID.

The settings, the listening history and the login are stored on the simulator as usual, so a test can check them after `RotorRobot.relaunch`.

A release build can't include any of this: it's only reachable from `integration_test/`, which no app entry point imports, and `play_by_hand.dart` refuses to run in release mode.

**What this can't show:** that Spotify behaves as the fake does. Real playback, the App Remote connection, switching apps, sound and haptics still need a phone.

## Writing a journey

`RotorRobot` (`support/rotor_robot.dart`) uses the app as a person does: it turns the wheel, presses its buttons and reads the screen.

- Start with `RotorRobot.install`, which clears the app's data and opens it. `prepare` changes the made-up Spotify before the launch.
- `go`, `choose` and `highlight` find rows by their title, at a turning speed that doesn't accelerate.
- Never use `pumpAndSettle`: a playing song always draws another frame, so it never settles. Wait for what should show, with `seeScreen`, `see`, `seeNowPlaying` or `waitUntil`.
- The simulator sometimes stops drawing, as when nothing shows its screen. The run goes on, since `FrameKeeper` then draws the frames, and the log says so. Its last line counts them, "drew 0 frames" when all was well.
- To see what follows a song, use `FakePlayer.skipToEnd` rather than waiting it out.

## The web player's page

`web_player_page.dart` is the exception: it runs the real bridge, web view and page of the [web player](web-player.md), with a made-up SDK (`support/fake_web_sdk.dart`) in place of Spotify's script. The test writes that page into the installed app, which only a simulator allows, so it's never part of a build. It covers loading, tokens, commands, addresses that must not load, disconnecting, a page that hangs and one that iOS ends, for which the script ends the simulator's own web processes. It runs before the journeys, whose apps could load pages of their own. It can't show that Spotify's SDK works, or any sound.

## By hand

`tool/e2e.sh play` keeps the real Live Activity. While it runs, the VM service extension `ext.rotor.spotify` changes the made-up Spotify: open the VM service URL that `flutter run` prints with `/ext.rotor.spotify?isolateId=<id>&do=<command>&value=<value>` added. The commands are `drop`, `running`, `installed`, `premium`, `online`, `latency` (ms), `pause`, `resume`, `next`, `end` and `seek` (seconds). Each answers with the player's state and the last calls to the bridge.
