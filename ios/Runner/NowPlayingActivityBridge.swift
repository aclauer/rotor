import ActivityKit
import Flutter
import UIKit

/// Starts, updates and ends Rotor's Live Activity, on the
/// `rotor/now_playing_activity` method channel.
///
/// Dart decides when (`NowPlayingActivityController` in
/// `lib/src/playback/now_playing_activity.dart`); this class only talks to
/// ActivityKit. Each call takes the content as a map: `title`, `artist`,
/// `album`, `durationMs`, `positionMs`, `positionAtMs` (milliseconds since
/// the epoch), `isPaused` and `imageId`.
///
/// - `start` answers false unless Rotor is in the foreground, as ActivityKit
///   requires, and Live Activities are allowed. It ends any activity left
///   from an earlier launch first.
/// - `update` answers false when there is no activity, such as after the
///   user dismissed it.
/// - `end` removes the activity at once.
///
/// The cover art comes from the Spotify app through `SpotifyRemoteBridge`
/// and arrives in a second update. It is shrunk to fit within
/// `artworkByteLimit`, because the whole content state must stay under 4 KB.
final class NowPlayingActivityBridge {
  static let channelName = "rotor/now_playing_activity"

  /// The most the JPEG thumbnail may take, leaving room for the text.
  static let artworkByteLimit = 2_400

  private var channel: FlutterMethodChannel?
  private var activity: Activity<NowPlayingAttributes>?
  private var content: NowPlayingAttributes.ContentState?
  private var imageId: String?
  private var artwork: Data?

  func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: Self.channelName, binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    self.channel = channel
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "start":
      result(start(args))
    case "update":
      result(update(args))
    case "end":
      end()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func start(_ args: [String: Any]) -> Bool {
    guard UIApplication.shared.applicationState == .active,
      ActivityAuthorizationInfo().areActivitiesEnabled
    else {
      return false
    }
    end()
    let state = contentState(args)
    do {
      activity = try Activity.request(
        attributes: NowPlayingAttributes(),
        content: ActivityContent(state: state, staleDate: staleDate(state)),
        pushType: nil)
    } catch {
      return false
    }
    content = state
    loadArtwork(args["imageId"] as? String)
    return true
  }

  private func update(_ args: [String: Any]) -> Bool {
    guard let activity = activity, activity.activityState == .active else {
      activity = nil
      return false
    }
    let state = contentState(args)
    send(state)
    loadArtwork(args["imageId"] as? String)
    return true
  }

  private func end() {
    activity = nil
    content = nil
    for activity in Activity<NowPlayingAttributes>.activities {
      Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
  }

  private func send(_ state: NowPlayingAttributes.ContentState) {
    guard let activity = activity else { return }
    content = state
    let content = ActivityContent(state: state, staleDate: staleDate(state))
    Task { await activity.update(content) }
  }

  /// Marks a playing track stale a little after it should have ended, in
  /// case no update comes, such as when Rotor was suspended.
  private func staleDate(_ state: NowPlayingAttributes.ContentState) -> Date? {
    state.isPaused ? nil : state.endDate.addingTimeInterval(10)
  }

  private func contentState(_ args: [String: Any]) -> NowPlayingAttributes.ContentState {
    func text(_ key: String) -> String { args[key] as? String ?? "" }
    func seconds(_ key: String) -> TimeInterval {
      TimeInterval((args[key] as? NSNumber)?.int64Value ?? 0) / 1000
    }
    let imageId = args["imageId"] as? String
    return NowPlayingAttributes.ContentState(
      title: text("title"),
      artist: text("artist"),
      album: text("album"),
      duration: seconds("durationMs"),
      position: seconds("positionMs"),
      positionDate: Date(timeIntervalSince1970: seconds("positionAtMs")),
      isPaused: args["isPaused"] as? Bool ?? false,
      artwork: imageId != nil && imageId == self.imageId ? artwork : nil)
  }

  /// Fetches the art for [imageId] once, then updates the activity with it.
  private func loadArtwork(_ imageId: String?) {
    guard imageId != self.imageId else { return }
    self.imageId = imageId
    artwork = nil
    guard let imageId = imageId else { return }
    SpotifyRemoteBridge.shared.fetchImage(imageId, size: CGSize(width: 128, height: 128)) {
      [weak self] image in
      guard let self = self, self.imageId == imageId, let image = image,
        let data = Self.thumbnail(image)
      else { return }
      self.artwork = data
      if var state = self.content {
        state.artwork = data
        self.send(state)
      }
    }
  }

  /// The largest JPEG of [image] that fits within `artworkByteLimit`.
  private static func thumbnail(_ image: UIImage) -> Data? {
    for side in [96, 80, 64, 48] as [CGFloat] {
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      let size = CGSize(width: side, height: side)
      let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
        image.draw(in: CGRect(origin: .zero, size: size))
      }
      for quality in [0.7, 0.5, 0.3] as [CGFloat] {
        if let data = small.jpegData(compressionQuality: quality),
          data.count <= artworkByteLimit
        {
          return data
        }
      }
    }
    return nil
  }
}
