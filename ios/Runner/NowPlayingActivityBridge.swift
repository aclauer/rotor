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
/// the epoch), `isPaused`, `imageId`, `trackUri`, `controlsEnabled` and
/// `playsHere`.
///
/// - `start` answers false unless Rotor is in the foreground, as ActivityKit
///   requires, and Live Activities are allowed. It ends any activity left
///   from an earlier launch first.
/// - `update` answers `showing`, `ended` or `dismissed`, as `ActivityStatus` in
///   Dart. A stale activity still takes updates. One that iOS ended stays on
///   the lock screen for hours, so it's removed.
/// - `check` answers the same, and changes nothing else.
/// - `setCover` takes the cover for an `imageId` that is a web address, which
///   the Spotify app can't be asked for. It answers whether it was kept.
/// - `end` removes the activity at once.
///
/// An activity outlives the app, and no other launch can update it. So any
/// left from an earlier launch end when Rotor starts, and `finish` ends the
/// current one when Rotor quits.
///
/// Updates run one after another in the order they were made, so the
/// latest content always wins. Every content state is trimmed to fit
/// ActivityKit's 4 KB limit (`fitted`), so a long title never loses an
/// update.
///
/// The cover art comes from the Spotify app through `SpotifyRemoteBridge`
/// and arrives in a later update. A failed fetch is tried again on the next
/// update for the same image.
///
/// The activity's "Spotify" link goes to Spotify, but iOS passes links from
/// a Live Activity to the app that owns it, so the bridge opens Spotify
/// links it receives.
final class NowPlayingActivityBridge: NSObject {
  static let channelName = "rotor/now_playing_activity"

  /// The most the encoded content state may take, below ActivityKit's 4 KB.
  static let contentByteLimit = 3_800

  /// The most the JPEG thumbnail may take.
  static let artworkByteLimit = 2_400

  private var channel: FlutterMethodChannel?
  private var activity: Activity<NowPlayingAttributes>?
  private var content: NowPlayingAttributes.ContentState?
  private var startedAt: Date?

  /// About how long iOS lets an activity run.
  private static let longestActivity: TimeInterval = 8 * 60 * 60 - 60

  /// The last request to ActivityKit; the next one waits for it.
  private var lastRequest: Task<Void, Never>?

  /// The image the content asks for, the one [artwork] shows, and the one
  /// being fetched.
  private var wantedImageId: String?
  private var artworkImageId: String?
  private var artwork: Data?
  private var loadingImageId: String?

  func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: Self.channelName, binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    self.channel = channel
    registrar.addSceneDelegate(self)
    end()
  }

  /// Ends the activity as Rotor quits, and waits a moment for it, as nothing
  /// runs after.
  func finish() {
    let existing = existingActivities
    guard !existing.isEmpty else { return }
    let ended = DispatchSemaphore(value: 0)
    Task.detached {
      for activity in existing {
        await activity.end(nil, dismissalPolicy: .immediate)
      }
      ended.signal()
    }
    _ = ended.wait(timeout: .now() + 1)
  }

  // Flutter calls this on the main thread, where all of the bridge's state
  // lives.
  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "start":
      result(start(args))
    case "update":
      result(update(args))
    case "check":
      result(status())
    case "setCover":
      guard let imageId = args["imageId"] as? String,
        let cover = args["cover"] as? FlutterStandardTypedData
      else {
        result(false)
        return
      }
      setCover(cover.data, for: imageId) { result($0) }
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
    wantedImageId = args["imageId"] as? String
    let state = Self.fitted(contentState(args))
    do {
      activity = try Activity.request(
        attributes: NowPlayingAttributes(),
        content: ActivityContent(state: state, staleDate: staleDate(state)),
        pushType: nil)
    } catch {
      return false
    }
    content = state
    startedAt = Date()
    loadArtwork()
    return true
  }

  /// What became of the activity, letting go of one that's gone.
  ///
  /// iOS ends an activity after 8 hours, and removes it some hours later. Once
  /// removed, it looks like one the user swiped away, except for its age.
  private func status() -> String {
    guard let activity = activity else { return "ended" }
    switch activity.activityState {
    case .dismissed:
      let lasted = startedAt.map { Date().timeIntervalSince($0) } ?? 0
      self.activity = nil
      content = nil
      return lasted < Self.longestActivity ? "dismissed" : "ended"
    case .ended:
      end()
      return "ended"
    default:
      return "showing"
    }
  }

  private func update(_ args: [String: Any]) -> String {
    let status = status()
    guard activity != nil else { return status }
    wantedImageId = args["imageId"] as? String
    send(contentState(args))
    loadArtwork()
    return status
  }

  /// The activities that exist now, and the current one even if iOS ended it
  /// and no longer lists it, as it may still be on the lock screen.
  private var existingActivities: [Activity<NowPlayingAttributes>] {
    let listed = Activity<NowPlayingAttributes>.activities
    guard let activity = activity, !listed.contains(where: { $0.id == activity.id }) else {
      return listed
    }
    return listed + [activity]
  }

  /// Ends the activities that exist now. They're listed before the request
  /// is queued, so an activity started right after is never among them.
  private func end() {
    let existing = existingActivities
    activity = nil
    content = nil
    guard !existing.isEmpty else { return }
    let previous = lastRequest
    lastRequest = Task {
      await previous?.value
      for activity in existing {
        await activity.end(nil, dismissalPolicy: .immediate)
      }
    }
  }

  private func send(_ state: NowPlayingAttributes.ContentState) {
    guard let activity = activity else { return }
    let state = Self.fitted(state)
    content = state
    let content = ActivityContent(state: state, staleDate: staleDate(state))
    let previous = lastRequest
    lastRequest = Task {
      await previous?.value
      await activity.update(content)
    }
  }

  /// How long a pause of music Rotor plays itself counts as news. Dart ends
  /// the activity by then, unless iOS suspended Rotor meanwhile.
  private static let pauseLimit: TimeInterval = 6 * 60

  /// Marks a playing track stale a little after it should have ended, in
  /// case no update comes, such as when Rotor was suspended.
  private func staleDate(_ state: NowPlayingAttributes.ContentState) -> Date? {
    guard state.isPaused else { return state.endDate.addingTimeInterval(10) }
    return state.playsHere == true
      ? state.positionDate.addingTimeInterval(Self.pauseLimit) : nil
  }

  private func contentState(_ args: [String: Any]) -> NowPlayingAttributes.ContentState {
    func text(_ key: String) -> String { args[key] as? String ?? "" }
    func seconds(_ key: String) -> TimeInterval {
      TimeInterval((args[key] as? NSNumber)?.int64Value ?? 0) / 1000
    }
    let imageId = args["imageId"] as? String
    let trackUri = args["trackUri"] as? String
    return NowPlayingAttributes.ContentState(
      title: text("title"),
      artist: text("artist"),
      album: text("album"),
      duration: seconds("durationMs"),
      position: seconds("positionMs"),
      positionDate: Date(timeIntervalSince1970: seconds("positionAtMs")),
      isPaused: args["isPaused"] as? Bool ?? false,
      artwork: imageId != nil && imageId == artworkImageId ? artwork : nil,
      trackUri: trackUri?.isEmpty == false ? trackUri : nil,
      controlsEnabled: args["controlsEnabled"] as? Bool ?? false,
      playsHere: args["playsHere"] as? Bool ?? false)
  }

  /// [state], shortened until its encoding fits within `contentByteLimit`:
  /// first the text, then without the art, then with shorter text.
  static func fitted(_ state: NowPlayingAttributes.ContentState)
    -> NowPlayingAttributes.ContentState
  {
    func fits(_ state: NowPlayingAttributes.ContentState) -> Bool {
      ((try? JSONEncoder().encode(state))?.count ?? Int.max) <= contentByteLimit
    }
    func shortened(_ state: NowPlayingAttributes.ContentState, to length: Int)
      -> NowPlayingAttributes.ContentState
    {
      var state = state
      state.title = clipped(state.title, length)
      state.artist = clipped(state.artist, length)
      state.album = clipped(state.album, length)
      if let uri = state.trackUri, uri.utf8.count > 100 {
        state.trackUri = nil
      }
      return state
    }
    if fits(state) {
      return state
    }
    var trimmed = shortened(state, to: 120)
    if fits(trimmed) {
      return trimmed
    }
    trimmed.artwork = nil
    for length in [120, 60, 30] {
      let shorter = shortened(trimmed, to: length)
      if fits(shorter) {
        return shorter
      }
    }
    // One character can hold any number of combining marks, so the last
    // resort limits bytes instead of characters.
    var capped = shortened(trimmed, to: 10)
    capped.title = byteClipped(capped.title, 200)
    capped.artist = byteClipped(capped.artist, 200)
    capped.album = byteClipped(capped.album, 200)
    if fits(capped) {
      return capped
    }
    capped.title = byteClipped(capped.title, 20)
    capped.artist = ""
    capped.album = ""
    capped.trackUri = nil
    return capped
  }

  private static func clipped(_ text: String, _ length: Int) -> String {
    text.count > length ? String(text.prefix(length - 1)) + "…" : text
  }

  /// [text] cut to at most [bytes] bytes of UTF-8, on a Unicode scalar
  /// boundary.
  private static func byteClipped(_ text: String, _ bytes: Int) -> String {
    guard text.utf8.count > bytes else { return text }
    var scalars = String.UnicodeScalarView()
    var count = 0
    for scalar in text.unicodeScalars {
      let size = String(scalar).utf8.count
      if count + size > bytes { break }
      scalars.append(scalar)
      count += size
    }
    return String(scalars)
  }

  /// Fetches the art the content asks for, unless it's shown or loading,
  /// then updates the activity with it.
  private func loadArtwork() {
    guard let imageId = wantedImageId, imageId != artworkImageId,
      imageId != loadingImageId, content?.playsHere != true
    else { return }
    loadingImageId = imageId
    SpotifyRemoteBridge.shared.fetchImage(imageId, size: CGSize(width: 128, height: 128)) {
      [weak self] image in
      guard let self = self else { return }
      if self.loadingImageId == imageId {
        self.loadingImageId = nil
      }
      // On failure nothing is kept, so the next update tries again.
      guard let image = image, let data = Self.thumbnail(image) else { return }
      self.show(data, for: imageId)
    }
  }

  /// Makes the thumbnail of [cover] off the main thread, then shows it.
  /// Answers whether the activity still wanted it.
  private func setCover(_ cover: Data, for imageId: String, done: @escaping (Bool) -> Void) {
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let data = UIImage(data: cover).flatMap { Self.thumbnail($0) }
      DispatchQueue.main.async {
        done(data.flatMap { self?.show($0, for: imageId) } ?? false)
      }
    }
  }

  /// Keeps the thumbnail of [imageId] and updates the activity, if it still
  /// wants it. Answers whether it did.
  @discardableResult
  private func show(_ thumbnail: Data, for imageId: String) -> Bool {
    guard wantedImageId == imageId, content != nil else { return false }
    artworkImageId = imageId
    artwork = thumbnail
    if var state = content {
      state.artwork = thumbnail
      send(state)
    }
    return true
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

  /// Whether [url] is a link to Spotify, which the activity's link uses.
  private static func isSpotifyLink(_ url: URL) -> Bool {
    url.scheme?.lowercased() == "spotify"
      || (url.scheme?.lowercased() == "https" && url.host?.lowercased() == "open.spotify.com")
  }

  private func openSpotifyLink(in contexts: Set<UIOpenURLContext>) -> Bool {
    guard let url = contexts.first(where: { Self.isSpotifyLink($0.url) })?.url else {
      return false
    }
    UIApplication.shared.open(url)
    return true
  }
}

// MARK: - FlutterSceneLifeCycleDelegate

extension NowPlayingActivityBridge: FlutterSceneLifeCycleDelegate {
  /// Opens a Spotify link from the activity in Spotify. Other URLs are left
  /// for others.
  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    openSpotifyLink(in: URLContexts)
  }

  /// Like `scene(_:openURLContexts:)`, for a link that launched Rotor.
  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    guard let contexts = connectionOptions?.urlContexts else { return false }
    return openSpotifyLink(in: contexts)
  }
}
