import Flutter
import SpotifyiOS
import UIKit

/// Rotor's bridge to the Spotify app, through the Spotify App Remote SDK.
///
/// Dart talks to it on the `rotor/spotify_remote` method channel and hears
/// about player states and disconnects on `rotor/spotify_remote/events`. The
/// Dart side, `MethodChannelSpotifyRemote` in
/// `lib/src/playback/spotify_remote.dart`, holds all the logic: this class
/// only passes calls to the SDK and reports what it answers. Keep the two in
/// sync.
///
/// Connecting works two ways:
/// - `connect` with an access token, which only reaches a Spotify app that
///   is already running.
/// - `authorize`, which switches to Spotify. Spotify starts playing and
///   opens the redirect URI with a token, which arrives here through
///   `scene(_:openURLContexts:)`; the bridge then connects with it.
///
/// Both answer once the connection is made or has failed. `authorize`
/// answers whether it really switched to Spotify (false when the bridge was
/// already connected).
///
/// When Rotor goes to the background, the bridge disconnects, as Spotify's
/// SDK asks, unless it is waiting for Spotify's return or the background
/// keepalive runs (`BackgroundKeepalive`). Then it disconnects when the
/// keepalive stops. The next command from Dart connects again.
///
/// The Live Activity also uses it, without Dart: its buttons play, pause and
/// skip (`activityTogglePlayPause`, `activitySkipNext`), and its cover art
/// comes from `fetchImage`.
final class SpotifyRemoteBridge: NSObject {
  static let shared = SpotifyRemoteBridge()

  static let channelName = "rotor/spotify_remote"

  private var appRemote: SPTAppRemote?
  private var remoteKey: String?
  private var redirectURL: URL?

  /// The `connect` or `authorize` call waiting for the connection.
  private var pendingConnection: FlutterResult?

  /// Whether Rotor switched to Spotify and waits for it to open the
  /// redirect URI.
  private var awaitingAuthorization = false

  private var eventSink: FlutterEventSink?

  /// The last player state Spotify reported.
  private var lastPlayerState: SPTAppRemotePlayerState?

  func register(with registrar: FlutterPluginRegistrar) {
    let methods = FlutterMethodChannel(
      name: Self.channelName, binaryMessenger: registrar.messenger())
    methods.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    let events = FlutterEventChannel(
      name: "\(Self.channelName)/events", binaryMessenger: registrar.messenger())
    events.setStreamHandler(self)
    // FlutterSceneDelegate passes opened URLs to the scene delegates of
    // plugins, so Spotify's return to the app reaches this bridge.
    registrar.addSceneDelegate(self)
  }

  // MARK: - Method calls

  private func handle(_ call: FlutterMethodCall, result answer: @escaping FlutterResult) {
    // Flutter takes answers on the main thread only.
    let result: FlutterResult = { value in Self.onMain { answer(value) } }
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "isSpotifyInstalled":
      result(isSpotifyInstalled)
    case "connect":
      connect(args, result: result)
    case "authorize":
      authorize(args, result: result)
    case "cancelAuthorization":
      if awaitingAuthorization {
        awaitingAuthorization = false
        finishConnection(error: FlutterError(
          code: "cancelled", message: "Spotify didn't return a token.", details: nil))
      }
      result(nil)
    case "disconnect":
      appRemote?.disconnect()
      result(nil)
    case "play":
      guard let uri = args["uri"] as? String else {
        result(argumentError("uri"))
        return
      }
      withPlayer(result) { player, done in player.play(uri, callback: done) }
    case "playInContext":
      playInContext(args, result: result)
    case "setShuffle":
      guard let enabled = args["enabled"] as? Bool else {
        result(argumentError("enabled"))
        return
      }
      withPlayer(result) { player, done in player.setShuffle(enabled, callback: done) }
    case "pause":
      withPlayer(result) { player, done in player.pause(done) }
    case "resume":
      withPlayer(result) { player, done in player.resume(done) }
    case "skipNext":
      withPlayer(result) { player, done in player.skip(toNext: done) }
    case "skipPrevious":
      withPlayer(result) { player, done in player.skip(toPrevious: done) }
    case "seekTo":
      guard let position = args["positionMs"] as? Int else {
        result(argumentError("positionMs"))
        return
      }
      withPlayer(result) { player, done in player.seek(toPosition: position, callback: done) }
    case "setPodcastPlaybackSpeed":
      guard let speed = (args["speed"] as? NSNumber)?.doubleValue else {
        result(argumentError("speed"))
        return
      }
      setPodcastPlaybackSpeed(speed, result: result)
    case "fetchImage":
      fetchImage(args, result: result)
    case "getPlayerState":
      withPlayer(result, answer: { state in
        (state as? SPTAppRemotePlayerState).map(Self.playerStateMap)
      }) { player, done in player.getPlayerState(done) }
    case "canPlayOnDemand":
      guard let remote = connectedRemote, let user = remote.userAPI else {
        result(notConnectedError())
        return
      }
      user.fetchCapabilities { capabilities, error in
        if let error = error {
          result(Self.requestError(error))
        } else {
          result((capabilities as? SPTAppRemoteUserCapabilities)?.canPlayOnDemand ?? true)
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private var isSpotifyInstalled: Bool {
    guard let url = URL(string: "spotify:") else { return false }
    return UIApplication.shared.canOpenURL(url)
  }

  private var connectedRemote: SPTAppRemote? {
    guard let remote = appRemote, remote.isConnected else { return nil }
    return remote
  }

  /// The App Remote for the client ID and redirect URI in [args], made again
  /// only when they change.
  private func remote(for args: [String: Any]) -> SPTAppRemote? {
    guard let clientID = args["clientId"] as? String, !clientID.isEmpty,
      let redirect = args["redirectUri"] as? String,
      let redirectURL = URL(string: redirect)
    else {
      return nil
    }
    let key = "\(clientID) \(redirect)"
    if let remote = appRemote, remoteKey == key {
      return remote
    }
    appRemote?.disconnect()
    let configuration = SPTConfiguration(clientID: clientID, redirectURL: redirectURL)
    let remote = SPTAppRemote(configuration: configuration, logLevel: .none)
    remote.delegate = self
    appRemote = remote
    remoteKey = key
    self.redirectURL = redirectURL
    return remote
  }

  private func connect(_ args: [String: Any], result: @escaping FlutterResult) {
    guard let remote = remote(for: args) else {
      result(argumentError("clientId or redirectUri"))
      return
    }
    guard let token = args["accessToken"] as? String, !token.isEmpty else {
      result(argumentError("accessToken"))
      return
    }
    if remote.isConnected {
      result(nil)
      return
    }
    startConnection(result)
    remote.connectionParameters.accessToken = token
    remote.connect()
  }

  private func authorize(_ args: [String: Any], result: @escaping FlutterResult) {
    guard let remote = remote(for: args) else {
      result(argumentError("clientId or redirectUri"))
      return
    }
    guard isSpotifyInstalled else {
      result(FlutterError(code: "notInstalled", message: "Spotify isn't installed.", details: nil))
      return
    }
    if remote.isConnected {
      // A token connect that Dart gave up on made it after all.
      result(false)
      return
    }
    startConnection(result)
    // Set first, so the callbacks of the token connect ended below are
    // ignored even if they come at once.
    awaitingAuthorization = true
    // Ends a token connect that may still be running, so it can't finish
    // this call.
    remote.disconnect()
    // An empty URI resumes what Spotify last played.
    let playURI = args["playUri"] as? String ?? ""
    remote.authorizeAndPlayURI(playURI) { [weak self] opened in
      guard let self = self, !opened, self.awaitingAuthorization else { return }
      self.awaitingAuthorization = false
      self.finishConnection(error: FlutterError(
        code: "notInstalled", message: "Spotify couldn't be opened.", details: nil))
    }
  }

  private func playInContext(_ args: [String: Any], result: @escaping FlutterResult) {
    guard let contextURI = args["contextUri"] as? String,
      let index = args["index"] as? Int
    else {
      result(argumentError("contextUri or index"))
      return
    }
    guard let remote = connectedRemote, let content = remote.contentAPI,
      let player = remote.playerAPI
    else {
      result(notConnectedError())
      return
    }
    content.fetchContentItem(forURI: contextURI) { item, error in
      guard let item = item as? SPTAppRemoteContentItem else {
        result(FlutterError(
          code: "contextFailed",
          message: error?.localizedDescription ?? "Spotify has no item for this URI.",
          details: nil))
        return
      }
      player.play(item, skipToTrackIndex: index) { _, error in
        result(error.map(Self.requestError))
      }
    }
  }

  /// Sets the podcast speed to the one Spotify offers closest to [speed].
  /// The SDK only takes the speed objects it lists itself.
  private func setPodcastPlaybackSpeed(_ speed: Double, result: @escaping FlutterResult) {
    guard let player = connectedRemote?.playerAPI else {
      result(notConnectedError())
      return
    }
    player.getAvailablePodcastPlaybackSpeeds { value, error in
      if let error = error {
        result(Self.requestError(error))
        return
      }
      let offered = (value as? [Any] ?? []).compactMap { $0 as? SPTAppRemotePodcastPlaybackSpeed }
      guard
        let closest = offered.min(by: {
          abs($0.value.doubleValue - speed) < abs($1.value.doubleValue - speed)
        })
      else {
        result(FlutterError(
          code: "requestFailed", message: "Spotify offers no podcast speeds.", details: nil))
        return
      }
      player.setPodcastPlaybackSpeed(closest) { _, error in
        result(error.map(Self.requestError))
      }
    }
  }

  /// Answers with the image for `imageId` as JPEG bytes, about `size` pixels
  /// square.
  private func fetchImage(_ args: [String: Any], result: @escaping FlutterResult) {
    guard let imageID = args["imageId"] as? String, !imageID.isEmpty else {
      result(argumentError("imageId"))
      return
    }
    guard let images = connectedRemote?.imageAPI else {
      result(notConnectedError())
      return
    }
    let side = CGFloat(args["size"] as? Int ?? 300)
    images.fetchImage(
      forItem: ImageReference(imageID), with: CGSize(width: side, height: side)
    ) { image, error in
      guard let image = image as? UIImage else {
        result(Self.requestError(error ?? NSError(domain: "rotor", code: 0)))
        return
      }
      // Encoding takes a moment: not on the main thread. Flutter takes the
      // answer on the main thread only.
      DispatchQueue.global(qos: .userInitiated).async {
        let data = image.jpegData(compressionQuality: 0.9)
        DispatchQueue.main.async {
          guard let data = data else {
            result(FlutterError(
              code: "requestFailed", message: "Couldn't encode the image.", details: nil))
            return
          }
          result(FlutterStandardTypedData(bytes: data))
        }
      }
    }
  }

  /// Runs [command] on the player and answers [result] with [answer] of what
  /// the SDK returns (nothing by default), or with its error.
  private func withPlayer(
    _ result: @escaping FlutterResult,
    answer: @escaping (Any?) -> Any? = { _ in nil },
    command: (SPTAppRemotePlayerAPI, @escaping SPTAppRemoteCallback) -> Void
  ) {
    guard let player = connectedRemote?.playerAPI else {
      result(notConnectedError())
      return
    }
    command(player) { value, error in
      if let error = error {
        result(Self.requestError(error))
      } else {
        result(answer(value))
      }
    }
  }

  // MARK: - Live Activity

  /// Plays or pauses for the Live Activity's button. Without a connection it
  /// does nothing: connecting may need a switch to Spotify, which a button
  /// on the lock screen can't make.
  @MainActor func activityTogglePlayPause() async {
    let paused = lastPlayerState?.isPaused ?? true
    await activityCommand { player, done in
      paused ? player.resume(done) : player.pause(done)
    }
  }

  /// Skips to the next track for the Live Activity's button. Like
  /// `activityTogglePlayPause`, it does nothing without a connection.
  @MainActor func activitySkipNext() async {
    await activityCommand { player, done in player.skip(toNext: done) }
  }

  @MainActor private func activityCommand(
    _ command: (SPTAppRemotePlayerAPI, @escaping SPTAppRemoteCallback) -> Void
  ) async {
    guard let player = connectedRemote?.playerAPI else { return }
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
      command(player) { _, _ in done.resume() }
    }
  }

  /// Loads the image with Spotify's [imageId] from the Spotify app, or
  /// answers nil, such as without a connection.
  func fetchImage(_ imageId: String, size: CGSize, completion: @escaping (UIImage?) -> Void) {
    Self.onMain {
      guard let images = self.connectedRemote?.imageAPI else {
        completion(nil)
        return
      }
      images.fetchImage(forItem: ImageReference(imageId), with: size) {
        image, _ in
        Self.onMain { completion(image as? UIImage) }
      }
    }
  }

  /// Disconnects if Rotor is in the background, where it only stayed
  /// connected for the keepalive.
  func disconnectIfInBackground() {
    Self.onMain {
      guard UIApplication.shared.applicationState == .background,
        !self.awaitingAuthorization, let remote = self.connectedRemote
      else { return }
      remote.disconnect()
    }
  }

  // MARK: - Connection

  private func startConnection(_ result: @escaping FlutterResult) {
    // A newer attempt replaces an older one, which can't finish anymore.
    finishConnection(error: FlutterError(
      code: "connectionFailed", message: "A newer connection attempt started.", details: nil))
    awaitingAuthorization = false
    pendingConnection = result
  }

  /// Answers the waiting `connect` or `authorize` call: with [error], or as
  /// connected (`authorize` answers true: it switched to Spotify).
  private func finishConnection(error: FlutterError?) {
    guard let result = pendingConnection else { return }
    pendingConnection = nil
    result(error ?? true)
  }

  private func argumentError(_ name: String) -> FlutterError {
    FlutterError(code: "invalidArguments", message: "Missing \(name).", details: nil)
  }

  private func notConnectedError() -> FlutterError {
    FlutterError(code: "notConnected", message: "Not connected to Spotify.", details: nil)
  }

  private static func requestError(_ error: Error) -> FlutterError {
    let nsError = error as NSError
    let code: String
    guard nsError.domain == SPTAppRemoteErrorDomain else {
      return FlutterError(
        code: "requestFailed", message: nsError.localizedDescription, details: nil)
    }
    switch nsError.code {
    case SPTAppRemoteErrorCode.connectionTerminatedError.rawValue:
      code = "connectionLost"
    case SPTAppRemoteErrorCode.connectionAttemptFailedError.rawValue,
      SPTAppRemoteErrorCode.backgroundWakeupFailedError.rawValue:
      code = "connectionFailed"
    default:
      code = "requestFailed"
    }
    return FlutterError(code: code, message: nsError.localizedDescription, details: nil)
  }

  private static func playerStateMap(_ state: SPTAppRemotePlayerState) -> [String: Any] {
    let track = state.track
    return [
      "trackUri": track.uri,
      "trackName": track.name,
      "artistName": track.artist.name,
      "albumName": track.album.name,
      "albumUri": track.album.uri,
      "imageId": track.imageIdentifier,
      "durationMs": Int(track.duration),
      "positionMs": state.playbackPosition,
      "isPaused": state.isPaused,
      "isEpisode": track.isEpisode,
      "contextUri": state.contextURI.absoluteString,
      "contextTitle": state.contextTitle,
      "playbackSpeed": state.playbackSpeed,
      "canSeek": state.playbackRestrictions.canSeek,
      "isShuffling": state.playbackOptions.isShuffling,
    ]
  }

  private func send(_ event: [String: Any]) {
    Self.onMain { self.eventSink?(event) }
  }

  private static func onMain(_ work: @escaping () -> Void) {
    if Thread.isMainThread {
      work()
    } else {
      DispatchQueue.main.async(execute: work)
    }
  }
}

/// An image identifier from a player state, in the form the SDK's image API
/// takes.
private final class ImageReference: NSObject, SPTAppRemoteImageRepresentable {
  let imageIdentifier: String

  init(_ imageIdentifier: String) {
    self.imageIdentifier = imageIdentifier
  }
}

// MARK: - SPTAppRemoteDelegate

extension SpotifyRemoteBridge: SPTAppRemoteDelegate {
  // Callbacks from a remote the bridge replaced are ignored.

  func appRemoteDidEstablishConnection(_ appRemote: SPTAppRemote) {
    guard appRemote === self.appRemote else { return }
    appRemote.playerAPI?.delegate = self
    appRemote.playerAPI?.subscribe(toPlayerState: { _, _ in })
    // While waiting for Spotify's return, the return finishes `authorize`.
    if !awaitingAuthorization {
      finishConnection(error: nil)
    }
  }

  func appRemote(_ appRemote: SPTAppRemote, didFailConnectionAttemptWithError error: Error?) {
    // While waiting for Spotify's return, this is the old token connect.
    guard appRemote === self.appRemote, !awaitingAuthorization else { return }
    finishConnection(error: FlutterError(
      code: "connectionFailed",
      message: error?.localizedDescription ?? "Couldn't connect to Spotify.",
      details: nil))
  }

  func appRemote(_ appRemote: SPTAppRemote, didDisconnectWithError error: Error?) {
    guard appRemote === self.appRemote else { return }
    var event: [String: Any] = ["event": "disconnected"]
    if let error = error {
      event["message"] = error.localizedDescription
    }
    send(event)
  }
}

// MARK: - SPTAppRemotePlayerStateDelegate

extension SpotifyRemoteBridge: SPTAppRemotePlayerStateDelegate {
  func playerStateDidChange(_ playerState: SPTAppRemotePlayerState) {
    lastPlayerState = playerState
    send(["event": "playerState", "state": Self.playerStateMap(playerState)])
  }
}

// MARK: - FlutterStreamHandler

extension SpotifyRemoteBridge: FlutterStreamHandler {
  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    eventSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }
}

// MARK: - FlutterSceneLifeCycleDelegate

extension SpotifyRemoteBridge: FlutterSceneLifeCycleDelegate {
  /// Takes Spotify's return to the app after `authorize`: the redirect URI
  /// with a token, or with an error. Other URLs are left for others.
  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    guard awaitingAuthorization, let remote = appRemote, let redirectURL = redirectURL,
      let url = URLContexts.first(where: { context in
        context.url.scheme?.lowercased() == redirectURL.scheme?.lowercased()
          && context.url.host?.lowercased() == redirectURL.host?.lowercased()
      })?.url
    else {
      return false
    }
    awaitingAuthorization = false
    let parameters = remote.authorizationParameters(from: url)
    if remote.isConnected {
      // Already connected: nothing more to do.
      finishConnection(error: nil)
    } else if let token = parameters?[SPTAppRemoteAccessTokenKey] {
      remote.connectionParameters.accessToken = token
      remote.connect()
    } else {
      let code = parameters?[SPTAppRemoteErrorKey] ?? "authorizationFailed"
      finishConnection(error: FlutterError(
        code: code == "access_denied" ? "cancelled" : "authorizationFailed",
        message: parameters?[SPTAppRemoteErrorDescriptionKey] ?? code,
        details: nil))
    }
    return true
  }

  /// Disconnects when Rotor goes to the background, as Spotify's SDK asks,
  /// unless Rotor is waiting for Spotify's return (switching to Spotify
  /// passes through here) or the keepalive runs. Not in
  /// `sceneWillResignActive`, which the switch also passes through. Dart
  /// hears about it and connects again on the next command.
  func sceneDidEnterBackground(_ scene: UIScene) {
    guard !awaitingAuthorization, !BackgroundKeepalive.shared.isRunning,
      let remote = appRemote, remote.isConnected
    else { return }
    remote.disconnect()
  }
}
