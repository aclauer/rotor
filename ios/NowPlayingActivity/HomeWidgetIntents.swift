import AppIntents

/// What the buttons of the home screen widget, and of the little player on
/// the lock screen, do, set by the app at launch.
///
/// The intents are built into both the app and the widget extension, but as
/// `LiveActivityIntent`s they only ever run in the app's process, which iOS
/// starts in the background if needed. In the extension the handler stays
/// unset.
enum HomeWidgetControls {
  /// Runs a command by the name `HomeWidgetCommand` gives it in Dart.
  static var run: ((String) async -> Void)?
}

/// The widget's play/pause button.
struct WidgetPlayPauseIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Play or Pause"
  static let isDiscoverable = false

  func perform() async throws -> some IntentResult {
    await HomeWidgetControls.run?("playPause")
    return .result()
  }
}

/// The widget's next track button.
struct WidgetNextIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Next Track"
  static let isDiscoverable = false

  func perform() async throws -> some IntentResult {
    await HomeWidgetControls.run?("next")
    return .result()
  }
}

/// The widget's previous track button.
struct WidgetPreviousIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Previous Track"
  static let isDiscoverable = false

  func perform() async throws -> some IntentResult {
    await HomeWidgetControls.run?("previous")
    return .result()
  }
}
