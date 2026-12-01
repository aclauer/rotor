import AVFoundation
import Flutter
import UIKit

/// Keeps Rotor running in the background by playing silence, on the
/// `rotor/background_keepalive` method channel (`start` and `stop`).
///
/// iOS suspends an app in the background unless it plays audio, and a
/// suspended Rotor can't hear Spotify's player states or update its Live
/// Activity. Spotify plays the music in its own app, so Rotor plays a looped
/// silent buffer instead, in the `.playback` category with `.mixWithOthers`:
/// it never interrupts or ducks Spotify. Dart decides when it runs
/// (`NowPlayingActivityController` in
/// `lib/src/playback/now_playing_activity.dart`): only while Spotify plays,
/// and for a few minutes after a pause. The App Store rejects this use of
/// background audio, which is fine for a sideloaded app; a setting turns it
/// off.
///
/// `start` answers whether the silence plays; Dart asks again on its next
/// check when it doesn't. Once started, it counts as running until `stop`,
/// and the engine restarts after interruptions (such as a phone call), route
/// changes and a reset of the media services.
final class BackgroundKeepalive {
  static let shared = BackgroundKeepalive()

  static let channelName = "rotor/background_keepalive"

  /// Whether it started and wasn't stopped. Stays true while an
  /// interruption silences it.
  private(set) var isRunning = false

  /// Called after it stops.
  var onStop: (() -> Void)?

  private var engine: AVAudioEngine?
  private var channel: FlutterMethodChannel?

  init() {
    // Routes and the engine's configuration change on their own, such as
    // when headphones connect; the engine stops then and starts again here.
    let center = NotificationCenter.default
    let session = AVAudioSession.sharedInstance()
    center.addObserver(
      forName: AVAudioSession.interruptionNotification, object: session, queue: .main
    ) { [weak self] notification in
      // The system stops the engine when an interruption begins and may
      // not say whether to resume, so it always starts again at the end.
      let value = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
      switch value.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) {
      case .began:
        self?.engine?.stop()
        self?.engine = nil
      case .ended:
        self?.restart()
      default:
        break
      }
    }
    center.addObserver(
      forName: AVAudioSession.routeChangeNotification, object: session, queue: .main
    ) { [weak self] _ in
      self?.restartIfStopped()
    }
    center.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
    ) { [weak self] notification in
      guard let self = self, notification.object as? AVAudioEngine === self.engine else { return }
      self.restart()
    }
    center.addObserver(
      forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: .main
    ) { [weak self] _ in
      self?.engine = nil
      self?.restart()
    }
  }

  func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: Self.channelName, binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "start":
        result(self?.start() ?? false)
      case "stop":
        self?.stop()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  /// Starts the silence. Answers whether it plays; if not, it doesn't count
  /// as running.
  func start() -> Bool {
    guard play() else { return false }
    isRunning = true
    return true
  }

  func stop() {
    guard isRunning else { return }
    isRunning = false
    engine?.stop()
    engine = nil
    try? AVAudioSession.sharedInstance().setActive(false)
    onStop?()
  }

  private func restart() {
    guard isRunning else { return }
    engine?.stop()
    engine = nil
    _ = play()
  }

  private func restartIfStopped() {
    guard isRunning, engine?.isRunning != true else { return }
    restart()
  }

  private func play() -> Bool {
    if engine?.isRunning == true {
      return true
    }
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      try session.setActive(true)
      let engine = self.engine ?? makeEngine()
      self.engine = engine
      try engine.start()
      (engine.attachedNodes.first { $0 is AVAudioPlayerNode } as? AVAudioPlayerNode)?.play()
      return true
    } catch {
      engine = nil
      return false
    }
  }

  private func makeEngine() -> AVAudioEngine {
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    // One second of silence.
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100)!
    buffer.frameLength = buffer.frameCapacity
    if let samples = buffer.floatChannelData?[0] {
      samples.update(repeating: 0, count: Int(buffer.frameLength))
    }
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: format)
    player.scheduleBuffer(buffer, at: nil, options: .loops)
    return engine
  }
}
