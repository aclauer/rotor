import AVFoundation
import CallKit
import Flutter
import Network
import UIKit
import WebKit

/// Plays Spotify in Rotor: runs Spotify's Web Playback SDK in a hidden
/// `WKWebView`, on the `rotor/web_player` method channel. Used by
/// `WebViewWebPlayer` in `lib/src/playback/web_player.dart`; see
/// `docs/web-player.md`.
///
/// Methods from Dart:
/// - `load` with `page`, `asset` and `frameScript`: loads the page in `asset`,
///   replacing the one before, and runs the script in the asset `frameScript`
///   in each of its frames, before their own. `page` is the caller's number
///   for it, sent back with each event. Answers whether it could.
/// - `unload`: stops the music and removes the page.
/// - `command` with `name` and `argument`: runs a player method. Answers the
///   name of a `WebPlayerCommandResult`.
/// - `soundInUse`: answers `call`, `other` for audio of another app, or
///   `none`. iOS counts the web view as another app while it plays.
/// - `isOffline`: answers whether the phone has no network at all.
/// - `token` with `page`, `request` and `token`: answers the page's token
///   request.
///
/// iOS may end the page's process at any time, such as while it's silent in
/// the background, and may only say so once the app is back in front. The
/// page then counts as gone: the web view is removed, `process_ended` is
/// sent, and the next `load` starts afresh.
///
/// Dart gets each message of the page, and each failure of the web view, as
/// an `event` call with `page`, `type` and `data`.
///
/// Until the first `load` there is no web view and no change to the audio
/// session. Nothing here logs: messages hold track names, and calls hold
/// access tokens.
final class WebPlayerBridge: NSObject {
  static let channelName = "rotor/web_player"

  /// The page's name for this object as a message handler.
  private static let handlerName = "rotor"

  /// The page's address. DRM needs a secure one, and nothing is requested
  /// from it: the page comes from the app.
  private static let baseURL = URL(string: "https://localhost/")!

  /// Where the SDK's own frame, which plays the audio, comes from.
  private static let sdkHost = "sdk.scdn.co"

  /// How long a page stays after it was told to close its connection, which
  /// it doesn't report as done.
  private static let disconnectGrace: TimeInterval = 0.5

  /// The most a page may stay in all, such as one that doesn't answer.
  private static let disconnectLimit: TimeInterval = 1.5

  private let channel: FlutterMethodChannel
  private let registrar: FlutterPluginRegistrar

  /// Knows the phone's network from the start, as it takes a moment too.
  private let network = NWPathMonitor()

  /// Made with the first page, as it takes a moment to know the calls.
  private var calls: CXCallObserver?

  private var webView: WKWebView?
  private var page = 0
  private var pageNavigation: WKNavigation?

  /// Whether the page finished loading, so that its functions exist.
  private var pageLoaded = false

  init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
    channel = FlutterMethodChannel(
      name: Self.channelName, binaryMessenger: registrar.messenger())
    super.init()
    network.start(queue: .main)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    NotificationCenter.default.addObserver(
      forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.checkPage()
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "load":
      guard let page = args["page"] as? Int, let asset = args["asset"] as? String else {
        result(false)
        return
      }
      result(load(page: page, asset: asset, frameScript: args["frameScript"] as? String))
    case "unload":
      unload { result(nil) }
    case "command":
      run(
        "return await window.rotor.command(name, argument)",
        ["name": args["name"] ?? NSNull(), "argument": args["argument"] ?? NSNull()]
      ) { [weak self] outcome in
        switch outcome {
        case .success(let value):
          result(value as? Bool == true ? "sent" : "nothingLoaded")
        case .failure:
          result(self?.webView == nil ? "notReady" : "failed")
        }
      }
    case "soundInUse":
      if calls?.calls.contains(where: { !$0.hasEnded }) ?? false {
        result("call")
      } else {
        result(AVAudioSession.sharedInstance().isOtherAudioPlaying ? "other" : "none")
      }
    case "isOffline":
      result(network.currentPath.status != .satisfied)
    case "token":
      // A page only gets the answers to its own requests.
      guard args["page"] as? Int == page else {
        result(nil)
        return
      }
      run(
        "window.rotor.provideToken(request, token); return true",
        ["request": args["request"] ?? NSNull(), "token": args["token"] ?? NSNull()]
      ) { _ in result(nil) }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - The page

  private func text(ofAsset asset: String) -> String? {
    Bundle.main.path(forResource: registrar.lookupKey(forAsset: asset), ofType: nil)
      .flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
  }

  private func load(page: Int, asset: String, frameScript: String?) -> Bool {
    unload {}
    if calls == nil {
      calls = CXCallObserver()
    }
    guard let window = Self.window(), let html = text(ofAsset: asset) else {
      return false
    }
    // Only the category, which lets the page play with the phone locked or
    // silenced. The web view activates a session of its own, and activating
    // the app's as well would interrupt it.
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)

    let configuration = WKWebViewConfiguration()
    configuration.allowsInlineMediaPlayback = true
    configuration.mediaTypesRequiringUserActionForPlayback = []
    configuration.userContentController.add(self, name: Self.handlerName)
    if let source = frameScript.flatMap(text(ofAsset:)) {
      // In the page's own world, where it can change what the frame calls.
      configuration.userContentController.addUserScript(
        WKUserScript(
          source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
    }

    // WebKit suspends a page that isn't in a window, so the view stays in
    // one, too small and faint to see and unable to take touches.
    let view = WKWebView(
      frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: configuration)
    view.alpha = 0.01
    view.isUserInteractionEnabled = false
    view.accessibilityElementsHidden = true
    view.navigationDelegate = self
    window.addSubview(view)

    self.page = page
    webView = view
    pageNavigation = view.loadHTMLString(html, baseURL: Self.baseURL)
    return true
  }

  /// Lets the page close its connection, so Spotify doesn't keep listing the
  /// device, then removes it, after `disconnectLimit` at most. The page
  /// counts as gone at once: a new one can load meanwhile.
  private func unload(completion: @escaping () -> Void) {
    guard let view = webView else {
      completion()
      return
    }
    release(view)
    var removed = false
    let remove = {
      guard !removed else { return }
      removed = true
      view.stopLoading()
      view.removeFromSuperview()
      completion()
    }
    view.callAsyncJavaScript(
      "await window.rotor.disconnect(); return true", arguments: [:], in: nil, in: .page
    ) { result in
      guard case .success = result else {
        remove()
        return
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.disconnectGrace, execute: remove)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.disconnectLimit, execute: remove)
  }

  /// Stops using [view] and listening to it.
  private func release(_ view: WKWebView) {
    webView = nil
    pageNavigation = nil
    pageLoaded = false
    view.navigationDelegate = nil
    view.configuration.userContentController.removeScriptMessageHandler(
      forName: Self.handlerName)
  }

  /// Runs the body of an async function in the page. Values go in as
  /// `arguments`, never as part of the script. Fails without reaching the
  /// web view when there is no page. A failure may mean the page is gone, so
  /// that is found out before `completion`.
  ///
  /// Every script must return a value WebKit can pass on, such as `true`:
  /// without one, WebKit may report the call as failed.
  private func run(
    _ body: String, _ arguments: [String: Any] = [:],
    completion: @escaping (Result<Any, Error>) -> Void
  ) {
    guard let webView else {
      completion(.failure(WKError(.webViewInvalidated)))
      return
    }
    webView.callAsyncJavaScript(body, arguments: arguments, in: nil, in: .page) {
      [weak self] result in
      guard case .failure = result, let self else {
        completion(result)
        return
      }
      self.checkPage { completion(result) }
    }
  }

  /// Finds out whether the loaded page is still there, for when its process
  /// ended and nothing said so.
  private func checkPage(completion: @escaping () -> Void = {}) {
    guard let view = webView, pageLoaded else {
      completion()
      return
    }
    view.callAsyncJavaScript(
      "return typeof window.rotor === 'object'", arguments: [:], in: nil, in: .page
    ) { [weak self] result in
      if (try? result.get()) as? Bool != true {
        self?.pageEnded(view)
      }
      completion()
    }
  }

  /// Removes a page whose process ended and tells Dart, once.
  private func pageEnded(_ view: WKWebView) {
    guard view === webView else { return }
    release(view)
    view.removeFromSuperview()
    send("process_ended")
  }

  private func send(_ type: String, _ data: [String: Any] = [:]) {
    channel.invokeMethod("event", arguments: ["page": page, "type": type, "data": data])
  }

  private static func window() -> UIWindow? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
    return windows.first { $0.isKeyWindow } ?? windows.first
  }
}

extension WebPlayerBridge: WKScriptMessageHandler {
  /// Takes messages only from Rotor's own page: the handler is also visible
  /// to the frames inside it.
  func userContentController(
    _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    guard
      let webView, message.webView === webView,
      message.frameInfo.isMainFrame,
      message.frameInfo.securityOrigin.host == Self.baseURL.host,
      let body = message.body as? [String: Any],
      let type = body["type"] as? String
    else { return }
    send(type, body["data"] as? [String: Any] ?? [:])
  }
}

extension WebPlayerBridge: WKNavigationDelegate {
  /// Allows Rotor's page in the main frame and the SDK's player in a frame
  /// inside it, and nothing else.
  func webView(
    _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    let url = navigationAction.request.url
    let allowed: Bool
    switch navigationAction.targetFrame?.isMainFrame {
    case true?:
      allowed = url == Self.baseURL
    case false?:
      allowed = url?.scheme == "https" && url?.host == Self.sdkHost
    case nil:
      // A new window.
      allowed = false
    }
    decisionHandler(allowed ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    if let navigation, navigation === pageNavigation {
      pageLoaded = true
    }
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    pageFailed(navigation, error)
  }

  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    pageFailed(navigation, error)
  }

  private func pageFailed(_ navigation: WKNavigation?, _ error: Error) {
    // A navigation that wasn't allowed also ends here; the page goes on.
    guard let navigation, navigation === pageNavigation else { return }
    send("page_failed", ["message": error.localizedDescription])
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    pageEnded(webView)
  }
}
