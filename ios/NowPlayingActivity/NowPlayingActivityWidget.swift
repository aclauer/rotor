import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct NowPlayingActivityBundle: WidgetBundle {
  var body: some Widget {
    NowPlayingActivityWidget()
    HomeWidget()
  }
}

/// Rotor's Live Activity, drawn like the iPod's Now Playing screen: a gray
/// title bar, the track, a progress bar with times, and small cover art.
///
/// Times and progress run from the content state's dates, so they move
/// without updates while playing and stand still while paused. Spotify's
/// policy asks for its name wherever playback is shown, so every view with
/// room for it says "Spotify", as a link to Spotify. Tapping elsewhere opens
/// Rotor. The buttons only show when `controlsEnabled` says they can work.
struct NowPlayingActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: NowPlayingAttributes.self) { context in
      if context.state.playsHere == true {
        PodLockScreenView(state: context.state, isStale: context.isStale)
      } else {
        LockScreenView(state: context.state)
          .activityBackgroundTint(Palette.screen)
          .activitySystemActionForegroundColor(Palette.text)
      }
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Artwork(data: context.state.artwork, size: 52)
            .padding(.leading, 4)
        }
        DynamicIslandExpandedRegion(.trailing) {
          VStack(alignment: .trailing, spacing: 6) {
            if context.state.controlsEnabled {
              Controls(
                isPaused: context.state.isPaused, playsHere: context.state.playsHere == true,
                tint: .white)
            }
            Attribution(trackUri: context.state.trackUri, color: .gray)
          }
          .padding(.trailing, 4)
        }
        DynamicIslandExpandedRegion(.center) {
          TrackText(state: context.state, primary: .white, secondary: .gray)
        }
        DynamicIslandExpandedRegion(.bottom) {
          Progress(state: context.state, timeColor: .gray, track: Color.white.opacity(0.25))
            .padding(.horizontal, 4)
        }
      } compactLeading: {
        Artwork(data: context.state.artwork, size: 22)
      } compactTrailing: {
        PlayStateGlyph(isPaused: context.state.isPaused)
      } minimal: {
        Artwork(data: context.state.artwork, size: 22)
      }
    }
  }
}

private enum Palette {
  static let screen = Color.white
  static let text = Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x11 / 255)
  static let secondaryText = Color(red: 0x6B / 255, green: 0x6B / 255, blue: 0x6B / 255)
  static let titleBar = LinearGradient(
    colors: [
      Color(red: 0xF4 / 255, green: 0xF4 / 255, blue: 0xF6 / 255),
      Color(red: 0xD9 / 255, green: 0xDB / 255, blue: 0xE0 / 255),
    ],
    startPoint: .top, endPoint: .bottom)
  static let titleBarDivider = Color(red: 0xC9 / 255, green: 0xC9 / 255, blue: 0xCC / 255)
  static let progress = Color(red: 0x1F / 255, green: 0x6F / 255, blue: 0xD1 / 255)
  static let progressTrack = Color(red: 0xE3 / 255, green: 0xE3 / 255, blue: 0xE6 / 255)
}

/// The little player of the home screen widget, for music Rotor plays itself.
/// iOS shows its own player above it. A tap opens Now Playing, through
/// `HomeWidgetBridge`.
///
/// Once the content is stale, Rotor hasn't said anything for longer than it
/// would have, such as after a crash. Then the song is only the last one
/// played.
private struct PodLockScreenView: View {
  /// The most iOS shows of a Live Activity on the lock screen.
  private static let height: CGFloat = 160

  let state: NowPlayingAttributes.ContentState
  let isStale: Bool

  var body: some View {
    PaletteReader { palette in
      PodFace(
        entry: entry, palette: palette, isWide: true, previous: WidgetPreviousIntent(),
        playPause: WidgetPlayPauseIntent(), next: WidgetNextIntent()
      )
      .frame(height: Self.height)
      .background(palette.body.vertical)
      .activitySystemActionForegroundColor(palette.wheelLabel)
      .widgetURL(nowPlayingURL)
    }
  }

  private var entry: PodEntry {
    PodEntry(
      date: state.positionDate,
      phase: isStale ? .lastPlayed : state.isPaused ? .paused : .playing,
      track: WidgetTrack(
        title: state.title, artist: state.artist, album: state.album, duration: state.duration,
        position: state.position, positionDate: state.positionDate, speed: 1,
        isPaused: state.isPaused, trackUri: state.trackUri, imageId: nil, artwork: state.artwork,
        isLive: !isStale),
      takesCommands: state.controlsEnabled)
  }
}

private struct LockScreenView: View {
  let state: NowPlayingAttributes.ContentState

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        Text("Now Playing")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(Palette.text)
        HStack {
          PlayStateGlyph(isPaused: state.isPaused, color: Palette.text)
          Spacer()
          Attribution(trackUri: state.trackUri, color: Palette.secondaryText)
        }
      }
      .padding(.horizontal, 12)
      .frame(height: 24)
      .background(Palette.titleBar)
      .overlay(alignment: .bottom) {
        Palette.titleBarDivider.frame(height: 1)
      }
      HStack(spacing: 12) {
        Artwork(data: state.artwork, size: 64)
        TrackText(state: state, primary: Palette.text, secondary: Palette.secondaryText)
        Spacer(minLength: 0)
        if state.controlsEnabled {
          Controls(isPaused: state.isPaused, playsHere: false, tint: Palette.text)
        }
      }
      .padding(.horizontal, 12)
      .padding(.top, 10)
      Progress(state: state, timeColor: Palette.secondaryText, track: Palette.progressTrack)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }
  }
}

private struct TrackText: View {
  let state: NowPlayingAttributes.ContentState
  let primary: Color
  let secondary: Color

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(state.title)
        .font(.system(size: 15, weight: .bold))
        .foregroundStyle(primary)
      Text(state.artist)
        .font(.system(size: 13))
        .foregroundStyle(primary)
      if !state.album.isEmpty {
        Text(state.album)
          .font(.system(size: 13))
          .foregroundStyle(secondary)
      }
    }
    .lineLimit(1)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// The progress bar with the elapsed time on the left and the remaining
/// time on the right, like the iPod's.
private struct Progress: View {
  let state: NowPlayingAttributes.ContentState
  let timeColor: Color
  let track: Color

  var body: some View {
    HStack(spacing: 6) {
      elapsed
        .frame(width: 40, alignment: .leading)
      bar
      remaining
        .frame(width: 44, alignment: .trailing)
    }
    .font(.system(size: 11, weight: .medium).monospacedDigit())
    .foregroundStyle(timeColor)
  }

  @ViewBuilder private var bar: some View {
    if state.isPaused || state.duration <= 0 {
      ProgressView(value: fraction)
        .progressViewStyle(.linear)
        .tint(Palette.progress)
        .background(track)
    } else {
      ProgressView(timerInterval: state.startDate...state.endDate, countsDown: false) {
        EmptyView()
      } currentValueLabel: {
        EmptyView()
      }
      .progressViewStyle(.linear)
      .tint(Palette.progress)
      .background(track)
    }
  }

  @ViewBuilder private var elapsed: some View {
    if state.isPaused {
      Text(Self.format(state.position))
    } else {
      Text(timerInterval: state.startDate...state.endDate, countsDown: false)
        .multilineTextAlignment(.leading)
    }
  }

  @ViewBuilder private var remaining: some View {
    if state.isPaused {
      Text("-" + Self.format(max(state.duration - state.position, 0)))
    } else {
      // A timer text takes all the width it's offered, so it's aligned
      // inside its frame rather than by a spacer.
      (Text("-") + Text(timerInterval: state.startDate...state.endDate, countsDown: true))
        .multilineTextAlignment(.trailing)
    }
  }

  private var fraction: Double {
    state.duration > 0 ? min(max(state.position / state.duration, 0), 1) : 0
  }

  private static func format(_ seconds: TimeInterval) -> String {
    let total = Int(seconds.rounded(.down))
    return String(format: "%d:%02d", total / 60, total % 60)
  }
}

/// The play/pause and next buttons. Those for music Rotor plays itself go
/// through the app's playback, and the others to the Spotify app.
private struct Controls: View {
  let isPaused: Bool
  let playsHere: Bool
  let tint: Color

  var body: some View {
    HStack(spacing: 14) {
      if playsHere {
        Button(intent: WidgetPlayPauseIntent()) { playPause }
        Button(intent: WidgetNextIntent()) { next }
      } else {
        Button(intent: TogglePlayPauseIntent()) { playPause }
        Button(intent: SkipNextIntent()) { next }
      }
    }
    .buttonStyle(.plain)
    .font(.system(size: 18))
    .foregroundStyle(tint)
  }

  private var playPause: some View { Image(systemName: isPaused ? "play.fill" : "pause.fill") }
  private var next: some View { Image(systemName: "forward.fill") }
}

private struct PlayStateGlyph: View {
  let isPaused: Bool
  var color: Color = Palette.progress

  var body: some View {
    Image(systemName: isPaused ? "pause.fill" : "play.fill")
      .font(.system(size: 11, weight: .bold))
      .foregroundStyle(color)
  }
}

/// "Spotify", linking to the track in Spotify, or to Spotify itself.
private struct Attribution: View {
  let trackUri: String?
  let color: Color

  var body: some View {
    Link(destination: destination) {
      Text("Spotify")
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(color)
    }
  }

  private var destination: URL {
    trackUri.flatMap(URL.init(string:)) ?? URL(string: "https://open.spotify.com")!
  }
}

/// The cover art, or a music note on gray when there is none.
private struct Artwork: View {
  let data: Data?
  let size: CGFloat

  var body: some View {
    Group {
      if let data = data, let image = UIImage(data: data) {
        Image(uiImage: image)
          .resizable()
          .aspectRatio(contentMode: .fill)
      } else {
        ZStack {
          Color(white: 0.85)
          Image(systemName: "music.note")
            .font(.system(size: size * 0.45))
            .foregroundStyle(Color(white: 0.55))
        }
      }
    }
    .frame(width: size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: size * 0.12))
  }
}
