import AppIntents
import SwiftUI
import WidgetKit

/// What the player shows at one moment.
struct PodEntry: TimelineEntry {
  enum Phase {
    case playing
    case paused

    /// Rotor doesn't know what plays now, only what played last.
    case lastPlayed

    /// Nothing to show, or the last track is old.
    case idle
  }

  let date: Date
  let phase: Phase

  /// The track, except when idle.
  let track: WidgetTrack?

  var heading: String {
    switch phase {
    case .playing, .paused: "Now Playing"
    case .lastPlayed: "Last Played"
    case .idle: "Rotor"
    }
  }

  /// Whether the player takes commands now, if what plays is known.
  var takesCommands = true

  /// Whether the wheel's buttons can work. Without them, a tap on the wheel
  /// opens Rotor, like the rest of the widget.
  var hasControls: Bool { takesCommands && (phase == .playing || phase == .paused) }
}

/// Gives [content] the colors for where it shows: the white player, the black
/// one, or lines for a tinted or clear home screen.
struct PaletteReader<Content: View>: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.widgetRenderingMode) private var mode
  @ViewBuilder let content: (WidgetPalette) -> Content

  var body: some View {
    content(mode == .fullColor ? (scheme == .dark ? .black : .white) : .accented)
  }
}

/// The little player: its screen, and its click wheel below, or beside it
/// when [isWide]. It fills the space it's given, which must be about
/// 170 x 170 points, or 160 or less high when wide.
///
/// The wheel's buttons run the given intents, and only show as buttons while
/// they can work ([PodEntry.hasControls]). The body around it is
/// [WidgetPalette.body], for the background.
struct PodFace<Previous: AppIntent, PlayPause: AppIntent, Next: AppIntent>: View {
  let entry: PodEntry
  let palette: WidgetPalette
  let isWide: Bool
  let previous: Previous
  let playPause: PlayPause
  let next: Next

  var body: some View {
    GeometryReader { area in
      if isWide {
        HStack(spacing: 14) {
          PodScreen(entry: entry, palette: palette, isWide: true)
          wheel(area.size.height - 28)
            .frame(width: area.size.height - 28)
        }
        .padding(14)
      } else {
        VStack(spacing: 0) {
          PodScreen(entry: entry, palette: palette, isWide: false)
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 6)
          wheel(area.size.height * 0.46)
            .padding(.bottom, 8)
        }
      }
    }
  }

  private func wheel(_ diameter: CGFloat) -> some View {
    ZStack {
      WheelFaceView(palette: palette, diameter: diameter)
        .accessibilityHidden(true)
      if entry.hasControls {
        WheelTouches(
          wheel: diameter, hasMenu: isWide, previous: previous, playPause: playPause, next: next)
      }
    }
    .frame(maxWidth: .infinity)
    .frame(height: diameter)
  }
}

private struct PodScreen: View {
  let entry: PodEntry
  let palette: WidgetPalette
  let isWide: Bool

  var body: some View {
    VStack(spacing: 0) {
      TitleBarView(
        entry: entry, palette: palette, height: isWide ? 18 : 13, inset: isWide ? 6 : 4,
        linksToSpotify: isWide)
      if let track = entry.track {
        if isWide {
          VStack(spacing: 6) {
            HStack(spacing: 8) {
              CoverView(data: track.artwork, palette: palette, side: 62)
              TrackLines(
                track: track, palette: palette, size: 13.5, titleLines: 2, showsAlbum: true)
              Spacer(minLength: 0)
            }
            PodProgress(entry: entry, palette: palette)
          }
          .padding(.horizontal, 8)
          .frame(maxHeight: .infinity)
        } else {
          HStack(spacing: 6) {
            CoverView(data: track.artwork, palette: palette, side: 42)
            TrackLines(track: track, palette: palette, size: 11.5, titleLines: 2)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 5)
          .frame(maxHeight: .infinity)
        }
      } else {
        IdleMenu(palette: palette, rowHeight: isWide ? 21 : 14.5, inset: isWide ? 6 : 4)
      }
    }
    .background(palette.screen)
    .clipShape(RoundedRectangle(cornerRadius: 3))
    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(palette.screenBorder, lineWidth: 1))
    .padding(isWide ? 3 : 2)
    .background(palette.bezel, in: RoundedRectangle(cornerRadius: 5))
  }
}

/// The colors of the little player, after `RotorTheme.classic` in
/// `lib/src/theme/rotor_theme.dart`.
///
/// The system draws a tinted or clear home screen from each view's opacity
/// alone, which would turn the solid body, screen and wheel into one blank
/// shape. There, [accented] draws them as faint panes and lines instead.
struct WidgetPalette {
  var body: [Color]
  var screen: Color
  var screenBorder: Color
  var bezel: Color
  var titleBar: [Color]
  var titleBarText: Color
  var divider: Color
  var text: Color
  var secondaryText: Color
  var wheel: [Color]
  var wheelBorder: Color
  var wheelLabel: Color
  var button: [Color]
  var selection: [Color]
  var selectionText: Color
  var progress: Color
  var emptyArt: Color
  var emptyArtIcon: Color

  /// The white iPod.
  static let white = WidgetPalette(
    body: [.white, Color(hex: 0xE6E6E8)], screen: .white,
    screenBorder: Color(hex: 0x0D0D0D), bezel: Color(hex: 0xD8D8DB),
    titleBar: [Color(hex: 0xF4F4F6), Color(hex: 0xD9DBE0)], titleBarText: Color(hex: 0x111111),
    divider: Color(hex: 0xC9C9CC), text: Color(hex: 0x111111),
    secondaryText: Color(hex: 0x6B6B6B), wheel: [Color(hex: 0xF7F7F8), Color(hex: 0xE4E4E7)],
    wheelBorder: Color(hex: 0xCFCFD3), wheelLabel: Color(hex: 0x9B9BA1),
    button: [.white, Color(hex: 0xECECEF)],
    selection: [Color(hex: 0x5AA6F0), Color(hex: 0x1F6FD1)], selectionText: .white,
    progress: Color(hex: 0x1F6FD1), emptyArt: Color(hex: 0xE3E3E6),
    emptyArtIcon: Color(hex: 0x9B9BA1))

  /// The black iPod: a dark body and wheel around the same lit screen.
  static let black: WidgetPalette = {
    var palette = white
    palette.body = [Color(hex: 0x3A3A3D), Color(hex: 0x1C1C1E)]
    palette.bezel = Color(hex: 0x0D0D0D)
    palette.wheel = [Color(hex: 0x232325), Color(hex: 0x161618)]
    palette.wheelBorder = Color(hex: 0x4A4A4E)
    palette.wheelLabel = Color(hex: 0xD0D0D4)
    palette.button = [Color(hex: 0x3A3A3D), Color(hex: 0x2A2A2C)]
    return palette
  }()

  static let accented = WidgetPalette(
    body: [.clear, .clear], screen: .white.opacity(0.1), screenBorder: .white.opacity(0.5),
    bezel: .clear, titleBar: [.white.opacity(0.2), .white.opacity(0.2)], titleBarText: .white,
    divider: .white.opacity(0.3), text: .white, secondaryText: .white.opacity(0.7),
    wheel: [.white.opacity(0.14), .white.opacity(0.14)], wheelBorder: .white.opacity(0.4),
    wheelLabel: .white, button: [.white.opacity(0.1), .white.opacity(0.1)],
    selection: [.white.opacity(0.35), .white.opacity(0.35)], selectionText: .white,
    progress: .white, emptyArt: .white.opacity(0.15), emptyArtIcon: .white.opacity(0.7))
}

extension Color {
  init(hex: UInt32) {
    self.init(
      red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
      blue: Double(hex & 255) / 255)
  }
}

extension [Color] {
  var vertical: LinearGradient {
    LinearGradient(colors: self, startPoint: .top, endPoint: .bottom)
  }
}

extension Font {
  static func pod(_ size: CGFloat, _ weight: PodWeight = .regular) -> Font {
    .custom("SourceSans3-\(weight.rawValue)", fixedSize: size)
  }

  enum PodWeight: String {
    case regular = "Regular"
    case semibold = "Semibold"
    case bold = "Bold"
  }
}

/// The icons printed on the click wheel, on the same 12-unit-tall grid as
/// `lib/src/device/transport_icons.dart`.
struct TransportGlyph: Shape {
  enum Kind { case previous, next, playPause }

  let kind: Kind

  static func width(_ kind: Kind) -> CGFloat { kind == .playPause ? 18.6 : 16 }

  func path(in rect: CGRect) -> Path {
    var path = Path()
    func triangle(_ x: CGFloat) {
      path.addLines([CGPoint(x: x, y: 0), CGPoint(x: x + 7, y: 6), CGPoint(x: x, y: 12)])
      path.closeSubpath()
    }
    triangle(0)
    if kind == .playPause {
      path.addRect(CGRect(x: 11, y: 0, width: 2.6, height: 12))
      path.addRect(CGRect(x: 16, y: 0, width: 2.6, height: 12))
    } else {
      triangle(7)
      path.addRect(CGRect(x: 14, y: 0, width: 2, height: 12))
    }
    let scale = rect.height / 12
    var transform = CGAffineTransform(translationX: rect.minX, y: rect.minY)
      .scaledBy(x: scale, y: scale)
    if kind == .previous {
      transform = transform.translatedBy(x: 16, y: 0).scaledBy(x: -1, y: 1)
    }
    return path.applying(transform)
  }
}

struct TransportIconView: View {
  let kind: TransportGlyph.Kind
  let height: CGFloat

  var body: some View {
    TransportGlyph(kind: kind)
      .frame(width: TransportGlyph.width(kind) * height / 12, height: height)
  }
}

/// The click wheel as it looks. [WheelTouches] makes it work.
struct WheelFaceView: View {
  let palette: WidgetPalette
  let diameter: CGFloat

  var body: some View {
    let icon = max(diameter * 0.065, 6)
    // The labels sit in the middle of the ring around the center button.
    let ring = diameter * 0.5 * 0.7
    ZStack {
      Circle().fill(palette.wheel.vertical)
      Circle().strokeBorder(palette.wheelBorder, lineWidth: 1)
      Circle().fill(palette.button.vertical)
        .overlay(Circle().strokeBorder(palette.wheelBorder, lineWidth: 1))
        .frame(width: diameter * 0.38, height: diameter * 0.38)
      Group {
        Text("MENU").font(.pod(max(diameter * 0.075, 7), .bold)).kerning(0.6).offset(y: -ring)
        TransportIconView(kind: .previous, height: icon).offset(x: -ring)
        TransportIconView(kind: .next, height: icon).offset(x: ring)
        TransportIconView(kind: .playPause, height: icon).offset(y: ring)
      }
      .foregroundStyle(palette.wheelLabel)
    }
    .frame(width: diameter, height: diameter)
  }
}

/// Touch areas over a wheel: the left side goes back, the right side skips
/// and the middle plays or pauses. The middle is as wide as the wheel's
/// center button, so each printed icon is inside its own area. The sides
/// fill the space they're given, so a small wheel still has areas big
/// enough to hit.
///
/// With [hasMenu], the top of the middle is left free, so MENU opens Rotor
/// like the rest of the widget.
struct WheelTouches<Previous: AppIntent, PlayPause: AppIntent, Next: AppIntent>: View {
  /// The diameter of the wheel under the areas.
  let wheel: CGFloat
  let hasMenu: Bool
  let previous: Previous
  let playPause: PlayPause
  let next: Next

  var body: some View {
    GeometryReader { area in
      let side = max((area.size.width - wheel * 0.4) / 2, 0)
      HStack(spacing: 0) {
        touch(previous, "Previous")
          .frame(width: side)
        VStack(spacing: 0) {
          if hasMenu {
            Color.clear.frame(height: area.size.height * 0.31)
          }
          touch(playPause, "Play or pause")
        }
        touch(next, "Next")
          .frame(width: side)
      }
    }
  }

  private func touch(_ intent: some AppIntent, _ label: String) -> some View {
    Button(intent: intent) {
      Color.white.opacity(0.001).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }
}

/// The whole cover, unaltered on every kind of home screen, as Spotify asks,
/// or a note without one.
struct CoverView: View {
  let data: Data?
  let palette: WidgetPalette
  let side: CGFloat

  private static let radius: CGFloat = 2

  var body: some View {
    Group {
      if let data = data, let image = UIImage(data: data) {
        cover(Image(uiImage: image).resizable())
          .aspectRatio(contentMode: .fit)
          .clipShape(RoundedRectangle(cornerRadius: Self.radius))
      } else {
        ZStack {
          palette.emptyArt
          Image(systemName: "music.note")
            .font(.system(size: side * 0.42))
            .foregroundStyle(palette.emptyArtIcon)
        }
        .clipShape(RoundedRectangle(cornerRadius: Self.radius))
      }
    }
    .frame(width: side, height: side)
    .accessibilityHidden(true)
  }

  @ViewBuilder private func cover(_ image: Image) -> some View {
    if #available(iOS 18.0, *) {
      image.widgetAccentedRenderingMode(.fullColor)
    } else {
      image
    }
  }
}

struct TitleBarView: View {
  let entry: PodEntry
  let palette: WidgetPalette
  var height: CGFloat = 18
  var inset: CGFloat = 6
  let linksToSpotify: Bool

  var body: some View {
    ZStack {
      Text(entry.heading)
        .font(.pod(height * 0.66, .semibold))
        .foregroundStyle(palette.titleBarText)
      HStack {
        if entry.phase == .playing || entry.phase == .paused {
          Image(systemName: entry.phase == .playing ? "play.fill" : "pause.fill")
            .font(.system(size: height * 0.42))
            .accessibilityLabel(entry.phase == .playing ? "Playing" : "Paused")
        }
        Spacer()
        if entry.track != nil {
          SpotifyCredit(
            entry: entry, size: height * 0.55, color: palette.titleBarText.opacity(0.65),
            isLink: linksToSpotify)
        }
      }
      .foregroundStyle(palette.titleBarText)
      .padding(.horizontal, inset)
    }
    .frame(maxWidth: .infinity)
    .frame(height: height)
    .background(palette.titleBar.vertical)
    .overlay(alignment: .bottom) { palette.divider.frame(height: 0.5) }
  }
}

/// "Spotify", which Spotify asks for wherever its music shows. As a link,
/// it opens the track there.
struct SpotifyCredit: View {
  let entry: PodEntry
  let size: CGFloat
  let color: Color

  /// Whether it's a link. Small widgets can't have any.
  let isLink: Bool

  var body: some View {
    let label = Text("Spotify").font(.pod(size, .semibold)).foregroundStyle(color)
    if isLink {
      Link(destination: destination) { label }
    } else {
      label
    }
  }

  private var destination: URL {
    entry.track?.trackUri.flatMap(URL.init(string:)) ?? URL(string: "https://open.spotify.com")!
  }
}

/// The main menu, which the iPod shows when nothing plays.
struct IdleMenu: View {
  let palette: WidgetPalette
  let rowHeight: CGFloat
  var inset: CGFloat = 6

  private static let rows = ["Music", "Podcasts", "Stats", "Extras", "Settings", "Shuffle Songs"]

  var body: some View {
    GeometryReader { area in
      VStack(spacing: 0) {
        ForEach(0..<min(Int(area.size.height / rowHeight), Self.rows.count), id: \.self) { index in
          HStack {
            Text(Self.rows[index]).font(.pod(rowHeight * 0.68, index == 0 ? .semibold : .regular))
            Spacer()
            if index < Self.rows.count - 1 {
              Image(systemName: "chevron.right").font(.system(size: rowHeight * 0.42, weight: .bold))
            }
          }
          .foregroundStyle(index == 0 ? palette.selectionText : palette.text)
          .padding(.horizontal, inset)
          .frame(height: rowHeight)
          .background {
            if index == 0 { palette.selection.vertical }
          }
        }
      }
    }
  }
}

struct TrackLines: View {
  let track: WidgetTrack
  let palette: WidgetPalette
  let size: CGFloat
  var titleLines = 1
  var showsAlbum = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(track.title).font(.pod(size, .bold)).foregroundStyle(palette.text)
        .lineLimit(titleLines)
      Text(track.artist).font(.pod(size * 0.88)).foregroundStyle(palette.text).lineLimit(1)
      if showsAlbum && !track.album.isEmpty {
        Text(track.album).font(.pod(size * 0.85)).foregroundStyle(palette.secondaryText)
          .lineLimit(1)
      }
    }
    .multilineTextAlignment(.leading)
    .truncationMode(.tail)
  }
}

/// The progress bar, with the times under it. While the track plays, both
/// move by themselves. It only shows while what plays is known.
struct PodProgress: View {
  let entry: PodEntry
  let palette: WidgetPalette

  var body: some View {
    if let track = entry.track, track.duration > 0,
      entry.phase == .playing || entry.phase == .paused
    {
      VStack(spacing: 1) {
        bar(track).tint(palette.progress).progressViewStyle(.linear)
        times(track)
          .font(.pod(10).monospacedDigit())
          .foregroundStyle(palette.secondaryText)
      }
    }
  }

  @ViewBuilder private func bar(_ track: WidgetTrack) -> some View {
    if entry.phase == .playing {
      ProgressView(timerInterval: track.startDate...track.endDate, countsDown: false) {
        EmptyView()
      } currentValueLabel: {
        EmptyView()
      }
    } else {
      ProgressView(value: min(max(track.position / track.duration, 0), 1))
    }
  }

  @ViewBuilder private func times(_ track: WidgetTrack) -> some View {
    if entry.phase == .paused {
      HStack {
        Text(Self.format(track.position))
        Spacer()
        Text("-" + Self.format(track.duration - track.position))
      }
    } else if track.speed == 1 {
      // A widget's timers run in real time, so at another speed they'd be
      // wrong and only the bar shows.
      HStack {
        Text(timerInterval: track.startDate...track.endDate, countsDown: false)
        Spacer()
        (Text("-") + Text(timerInterval: track.startDate...track.endDate, countsDown: true))
          .multilineTextAlignment(.trailing)
      }
    }
  }

  private static func format(_ seconds: TimeInterval) -> String {
    let total = Int(max(seconds, 0))
    let time = String(format: "%d:%02d", total / 60 % 60, total % 60)
    guard total >= 3600 else { return time }
    return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
  }
}
