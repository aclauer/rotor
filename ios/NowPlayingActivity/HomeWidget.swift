import SwiftUI
import WidgetKit

/// Reads the track the app saved. The app reloads the widget whenever it
/// changes, so between reloads the timeline plans for hearing nothing more:
/// what plays isn't known past the end of the track, or long after Rotor last
/// confirmed it, and an old track leaves the screen.
struct PodProvider: TimelineProvider {
  /// How long after a track's end the next one may take to be reported.
  static let endGrace: TimeInterval = 10

  /// How long what plays counts as known after Rotor last confirmed it.
  /// Rotor says so when it stops listening; this is for when it couldn't,
  /// such as after a crash. Longer than `HomeWidgetController.confirmEvery`.
  static let confirmedLimit: TimeInterval = 15 * 60

  /// How long the last track stays on the screen.
  static let lastPlayedLimit: TimeInterval = 8 * 60 * 60

  func placeholder(in context: Context) -> PodEntry { Self.idle(at: Date()) }

  func getSnapshot(in context: Context, completion: @escaping (PodEntry) -> Void) {
    completion(Self.entries(for: WidgetTrackStore.load(), at: Date())[0])
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<PodEntry>) -> Void) {
    let entries = Self.entries(for: WidgetTrackStore.load(), at: Date())
    // Reads the track again when the timeline would give it up, in case iOS
    // put off a reload the app asked for.
    let next = entries.dropFirst().first { $0.phase == .lastPlayed }
    completion(Timeline(entries: entries, policy: next.map { .after($0.date) } ?? .never))
  }

  /// What to show from [now] on, if nothing more is heard. Never empty.
  static func entries(for track: WidgetTrack?, at now: Date) -> [PodEntry] {
    guard let track = track else { return [idle(at: now)] }
    // Until when what plays counts as known.
    let confirmed = track.confirmedAt.addingTimeInterval(confirmedLimit)
    let known =
      track.isPaused ? confirmed : min(confirmed, track.endDate.addingTimeInterval(endGrace))
    let lastNews = track.isPaused ? track.positionDate : min(track.endDate, now)
    var entries: [PodEntry] = []
    if track.isLive && now < known {
      entries.append(
        PodEntry(date: now, phase: track.isPaused ? .paused : .playing, track: track))
    }
    let lastPlayedDate = entries.isEmpty ? now : known
    let idleDate = (entries.isEmpty ? lastNews : known).addingTimeInterval(lastPlayedLimit)
    if lastPlayedDate < idleDate {
      entries.append(PodEntry(date: lastPlayedDate, phase: .lastPlayed, track: track))
    }
    entries.append(idle(at: max(idleDate, now)))
    return entries
  }

  private static func idle(at date: Date) -> PodEntry {
    PodEntry(date: date, phase: .idle, track: nil)
  }
}

/// Rotor's home screen widget: a little player with its screen and click
/// wheel, white on a light home screen and black on a dark one.
///
/// The wheel plays, pauses and skips while Rotor is connected. A tap
/// anywhere else opens Rotor, on Now Playing when a track shows.
struct HomeWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: WidgetTrackStore.kind, provider: PodProvider()) { entry in
      HomeWidgetView(entry: entry)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(for: .widget) {
          PaletteReader { $0.body.vertical }
        }
        .widgetURL(Self.url(for: entry))
    }
    .configurationDisplayName("Now Playing")
    .description("What Spotify plays, with a click wheel to control it.")
    .supportedFamilies([.systemSmall, .systemMedium])
    .contentMarginsDisabled()
  }

  /// The host is what `HomeWidgetBridge` in the app looks for.
  private static func url(for entry: PodEntry) -> URL? {
    let scheme = Bundle.main.object(forInfoDictionaryKey: "RotorURLScheme") as? String ?? ""
    return URL(string: "\(scheme)://\(entry.track == nil ? "home" : "now-playing")")
  }
}

private struct HomeWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let entry: PodEntry

  var body: some View {
    PaletteReader { palette in
      PodFace(
        entry: entry, palette: palette, isWide: family != .systemSmall,
        previous: WidgetPreviousIntent(), playPause: WidgetPlayPauseIntent(),
        next: WidgetNextIntent())
    }
  }
}
