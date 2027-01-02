import AudioToolbox
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var clickSound: ClickSoundBridge?
  private let nowPlayingActivity = NowPlayingActivityBridge()
  private var webPlayer: WebPlayerBridge?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RotorSpotifyRemote") {
      SpotifyRemoteBridge.shared.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ClickSoundBridge") {
      clickSound = ClickSoundBridge(registrar: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RotorNowPlayingActivity") {
      nowPlayingActivity.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RotorHomeWidget") {
      HomeWidgetBridge.shared.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RotorBackgroundKeepalive") {
      BackgroundKeepalive.shared.register(with: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RotorWebPlayer") {
      webPlayer = WebPlayerBridge(registrar: registrar)
    }
  }

  override func application(
    _ application: UIApplication,
    willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Set before launch finishes: a button of the Live Activity or the home
    // screen widget can launch Rotor in the background just to run its intent.
    NowPlayingControls.togglePlayPause = { await SpotifyRemoteBridge.shared.activityTogglePlayPause() }
    NowPlayingControls.skipNext = { await SpotifyRemoteBridge.shared.activitySkipNext() }
    HomeWidgetControls.run = { await HomeWidgetBridge.shared.run($0) }
    BackgroundKeepalive.shared.onStop = { SpotifyRemoteBridge.shared.disconnectIfInBackground() }
    return super.application(application, willFinishLaunchingWithOptions: launchOptions)
  }

  /// Rotor won't hear what plays any more, so the widget and the Live Activity
  /// mustn't go on as if it did. iOS doesn't always call this; both have
  /// their own limits for when it doesn't.
  override func applicationWillTerminate(_ application: UIApplication) {
    HomeWidgetBridge.shared.finishWithLastPlayed()
    nowPlayingActivity.finish()
    super.applicationWillTerminate(application)
  }
}

/// Plays the click wheel's click as a system sound, the way the keyboard
/// clicks: it starts at once, mixes with other apps' audio and is silenced
/// by the ring/silent switch. Used by `SystemSoundClickVoices` in
/// `lib/src/feedback/click_sound.dart`.
final class ClickSoundBridge {
  private let channel: FlutterMethodChannel
  private let registrar: FlutterPluginRegistrar
  private var soundID: SystemSoundID = 0

  init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
    channel = FlutterMethodChannel(
      name: "rotor/click_sound", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "load":
      guard
        let args = call.arguments as? [String: Any],
        let asset = args["asset"] as? String
      else {
        result(false)
        return
      }
      result(load(asset: asset))
    case "play":
      if soundID != 0 {
        AudioServicesPlaySystemSound(soundID)
      }
      result(nil)
    case "dispose":
      unload()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func load(asset: String) -> Bool {
    if soundID != 0 {
      return true
    }
    let key = registrar.lookupKey(forAsset: asset)
    guard let path = Bundle.main.path(forResource: key, ofType: nil) else {
      return false
    }
    var id: SystemSoundID = 0
    let status = AudioServicesCreateSystemSoundID(URL(fileURLWithPath: path) as CFURL, &id)
    guard status == kAudioServicesNoError else {
      return false
    }
    soundID = id
    return true
  }

  private func unload() {
    if soundID != 0 {
      AudioServicesDisposeSystemSoundID(soundID)
      soundID = 0
    }
  }
}
