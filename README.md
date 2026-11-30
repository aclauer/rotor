# Rotor

A click-wheel music player for iOS and Android that plays your Spotify library.

## Requirements

- Flutter (stable), at the version pinned in `pubspec.yaml`
- Xcode with the iOS platform installed, for iOS builds (iOS 17.0 or later)
- Android SDK, for Android builds (Android 8.0, API 26, or later)

## Build and run

```sh
flutter pub get
flutter run
```

## Checks

```sh
dart format .
flutter analyze
flutter test
```

## Theming

Every color, gradient, font and size comes from a `RotorTheme` (`lib/src/theme/rotor_theme.dart`). `RotorApp` provides it to the widget tree, and widgets read it with `RotorTheme.of(context)` instead of hard-coding values. `RotorTheme.classic` is the default. Make a variant with `copyWith`.

## Fonts

Rotor bundles [Source Sans 3](https://github.com/adobe-fonts/source-sans) by Adobe, under the SIL Open Font License 1.1 (`assets/fonts/source_sans_3/OFL.txt`). The license is added to the app's license list at startup.

## Docs

- [Click wheel](docs/click-wheel.md): how touches become steps, haptic ticks and button taps
