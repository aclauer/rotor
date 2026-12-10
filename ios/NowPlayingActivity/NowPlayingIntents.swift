import AppIntents

/// What the Live Activity's buttons do, set by the app at launch.
///
/// The intents are built into both the app and the widget extension, but as
/// `LiveActivityIntent`s they only ever run in the app's process. In the
/// extension the handlers stay unset.
enum NowPlayingControls {
  static var togglePlayPause: (() async -> Void)?
  static var skipNext: (() async -> Void)?
}

/// The Live Activity's play/pause button.
struct TogglePlayPauseIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Play or Pause"
  static let isDiscoverable = false

  func perform() async throws -> some IntentResult {
    await NowPlayingControls.togglePlayPause?()
    return .result()
  }
}

/// The Live Activity's next track button.
struct SkipNextIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Next Track"
  static let isDiscoverable = false

  func perform() async throws -> some IntentResult {
    await NowPlayingControls.skipNext?()
    return .result()
  }
}
