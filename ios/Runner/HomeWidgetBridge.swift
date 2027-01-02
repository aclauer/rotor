import Flutter
import UIKit
import WidgetKit

/// Passes the track to the home screen widget, and the widget's buttons and
/// taps to Dart, on the `rotor/home_widget` method channel.
///
/// Dart decides what the widget shows and when (`HomeWidgetController` in
/// `lib/src/playback/home_widget.dart`), and runs the buttons through the
/// app's playback. This class saves the track in `WidgetTrackStore` and asks
/// WidgetKit to draw it.
///
/// From Dart:
/// - `isAdded` answers whether the widget is on the home screen.
/// - `show` takes the track as a map. Without a `cover`, it keeps the one it
///   has for the same `imageId`. It answers once the track is saved.
/// - `showLastPlayed` marks the track as only the last one known.
/// - `clear` removes it.
/// - `takeTap` answers whether a tap on the widget launched Rotor.
///
/// To Dart:
/// - `command` with a button's name, answered by whether it could run.
/// - `tapped`, for a tap while Rotor runs.
/// - `empty`, when a widget with no track was drawn, such as one just added.
///
/// All of its state lives on the main thread.
final class HomeWidgetBridge: NSObject {
  static let shared = HomeWidgetBridge()

  static let channelName = "rotor/home_widget"

  /// The host of the URL the widget opens Rotor with while it shows a track.
  static let nowPlayingHost = "now-playing"

  /// The longest side of the saved cover, in pixels.
  private static let coverSide: CGFloat = 330

  /// How long a button waits for Dart before it counts as failed.
  private static let commandTimeout: TimeInterval = 8

  /// Where tracks are saved, in the order they came.
  private let queue = DispatchQueue(label: "rotor.home_widget", qos: .userInitiated)

  private var channel: FlutterMethodChannel?
  private var tapPending = false

  func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: Self.channelName, binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    self.channel = channel
    registrar.addSceneDelegate(self)
    if let name = WidgetTrackStore.emptyNotification {
      CFNotificationCenterAddObserver(
        CFNotificationCenterGetDarwinNotifyCenter(), nil,
        { _, _, _, _, _ in
          DispatchQueue.main.async {
            HomeWidgetBridge.shared.channel?.invokeMethod("empty", arguments: nil)
          }
        }, name.rawValue, nil, .deliverImmediately)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isAdded":
      WidgetCenter.shared.getCurrentConfigurations { widgets in
        // When iOS can't say, the widget may be there.
        let isAdded = (try? widgets.get())?.contains { $0.kind == WidgetTrackStore.kind } ?? true
        DispatchQueue.main.async { result(isAdded) }
      }
    case "show":
      let args = call.arguments as? [String: Any] ?? [:]
      inOrder({ Self.show(args) }) { result(nil) }
    case "showLastPlayed":
      inOrder(Self.showLastPlayed) { result(nil) }
    case "clear":
      inOrder(Self.clear) { result(nil) }
    case "takeTap":
      result(tapPending)
      tapPending = false
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Runs [work], such as decoding a cover and saving the track, off the main
  /// thread and one after the other, then [done] on it.
  private func inOrder(_ work: @escaping () -> Void, then done: @escaping () -> Void) {
    queue.async {
      work()
      DispatchQueue.main.async(execute: done)
    }
  }

  private static func show(_ args: [String: Any]) {
    func text(_ key: String) -> String { args[key] as? String ?? "" }
    func number(_ key: String) -> Double { (args[key] as? NSNumber)?.doubleValue ?? 0 }
    let imageId = args["imageId"] as? String
    var artwork = (args["cover"] as? FlutterStandardTypedData).flatMap { thumbnail($0.data) }
    if artwork == nil, imageId != nil, let saved = WidgetTrackStore.load(),
      saved.imageId == imageId
    {
      artwork = saved.artwork
    }
    let speed = number("speed")
    save(
      WidgetTrack(
        title: text("title"), artist: text("artist"), album: text("album"),
        duration: number("durationMs") / 1000, position: number("positionMs") / 1000,
        positionDate: Date(timeIntervalSince1970: number("positionAtMs") / 1000),
        speed: speed > 0 ? speed : 1, isPaused: args["isPaused"] as? Bool ?? false,
        trackUri: args["trackUri"] as? String, imageId: imageId, artwork: artwork, isLive: true))
  }

  /// Rotor no longer knows what plays, so the widget stops saying it does.
  private static func showLastPlayed() {
    guard var track = WidgetTrackStore.load(), track.isLive else { return }
    track.isLive = false
    save(track)
  }

  /// Like `showLastPlayed`, done by the time it returns, for when Rotor ends.
  func finishWithLastPlayed() {
    queue.sync(execute: Self.showLastPlayed)
  }

  /// Only redraws the widget if a track was removed: a widget drawn without
  /// one says so to Rotor, which must not end in another redraw.
  private static func clear() {
    if WidgetTrackStore.remove() {
      redraw()
    }
  }

  private static func save(_ track: WidgetTrack) {
    if WidgetTrackStore.save(track) {
      redraw()
    }
  }

  private static func redraw() {
    WidgetCenter.shared.reloadTimelines(ofKind: WidgetTrackStore.kind)
  }

  /// [data] as a JPEG small enough for the keychain and a widget's memory,
  /// whole and in its own proportions.
  private static func thumbnail(_ data: Data) -> Data? {
    guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else {
      return nil
    }
    let scale = min(coverSide / max(image.size.width, image.size.height), 1)
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: size, format: format).image { _ in
      image.draw(in: CGRect(origin: .zero, size: size))
    }.jpegData(compressionQuality: 0.8)
  }

  /// Runs a button's command in Dart. When it can't run, such as when iOS
  /// started Rotor just for the button, the widget stops offering buttons
  /// and opens Rotor instead.
  @MainActor func run(_ command: String) async {
    let didRun = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
      guard let channel = channel else {
        done.resume(returning: false)
        return
      }
      var isWaiting = true
      let finish = { (answer: Bool) in
        guard isWaiting else { return }
        isWaiting = false
        done.resume(returning: answer)
      }
      channel.invokeMethod("command", arguments: command) { finish(($0 as? Bool) ?? false) }
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.commandTimeout) { finish(false) }
    }
    if !didRun {
      // Saved before this ends, as iOS then redraws the widget.
      await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
        inOrder(Self.showLastPlayed) { done.resume() }
      }
    }
  }

  private func takeTap(_ contexts: Set<UIOpenURLContext>) -> Bool {
    guard contexts.contains(where: { $0.url.host == Self.nowPlayingHost }) else { return false }
    tapPending = true
    channel?.invokeMethod("tapped", arguments: nil) { [weak self] answer in
      if (answer as? Bool) == true {
        self?.tapPending = false
      }
    }
    return true
  }
}

extension HomeWidgetBridge: FlutterSceneLifeCycleDelegate {
  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    takeTap(URLContexts)
  }

  /// Like `scene(_:openURLContexts:)`, for a tap that launched Rotor.
  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    guard let contexts = connectionOptions?.urlContexts, !contexts.isEmpty else { return false }
    guard contexts.contains(where: { $0.url.host == Self.nowPlayingHost }) else { return false }
    // Dart isn't listening yet: it asks with `takeTap`.
    tapPending = true
    return true
  }
}
