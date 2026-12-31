import Foundation
import Security
import os

/// The track the home screen widget shows. Built into both the app, which
/// saves it, and the widget extension, which draws it.
///
/// It only holds what the widget shows on screen, or opens when tapped:
/// never tokens or account details.
struct WidgetTrack: Codable, Equatable {
  var title: String

  /// The artist, or for an episode, the show.
  var artist: String
  var album: String

  /// The track's length, in seconds.
  var duration: TimeInterval

  /// How far into the track playback was, in seconds, at [positionDate],
  /// when Spotify last said what plays.
  var position: TimeInterval
  var positionDate: Date

  /// How fast playback moves, such as 1.5 for a podcast at 1.5x.
  var speed: Double
  var isPaused: Bool
  var trackUri: String?

  /// Spotify's identifier for the cover, and the cover as a small JPEG.
  var imageId: String?
  var artwork: Data?

  /// Whether Rotor is connected, so it knows what plays and the buttons
  /// work. Otherwise this is only the last track it knew of.
  var isLive: Bool

  /// When the track would have started, had it played without pauses.
  var startDate: Date { positionDate.addingTimeInterval(-position / speed) }

  /// When the track ends if it keeps playing.
  var endDate: Date {
    positionDate.addingTimeInterval(max(duration - position, 0) / speed)
  }
}

/// Where the app leaves the [WidgetTrack] for the widget: one item in a
/// keychain group both can open.
///
/// A shared keychain group needs no registration with Apple, so a free team
/// can sign it from the command line, unlike an App Group. The item stays on
/// this device, and can be read while it's locked once it has been unlocked
/// after a restart.
enum WidgetTrackStore {
  /// The widget's kind, for reloading it.
  static let kind = "RotorNowPlaying"

  /// The Darwin notification the extension posts when it draws a widget with
  /// no track saved, such as one just added. It carries nothing.
  static var emptyNotification: CFNotificationName? {
    (Bundle.main.object(forInfoDictionaryKey: "RotorSharedKeychainGroup") as? String)
      .map { CFNotificationName("\($0).empty" as CFString) }
  }

  private static let logger = Logger(subsystem: "rotor", category: "HomeWidget")

  private static var query: [CFString: Any]? {
    guard
      let group = Bundle.main.object(forInfoDictionaryKey: "RotorSharedKeychainGroup") as? String,
      !group.isEmpty
    else { return nil }
    return [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: "rotor.widget",
      kSecAttrAccount: "now-playing",
      kSecAttrAccessGroup: group,
    ]
  }

  static func load() -> WidgetTrack? {
    guard var query = query else { return nil }
    query[kSecReturnData] = true
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
      let data = item as? Data
    else { return nil }
    return try? PropertyListDecoder().decode(WidgetTrack.self, from: data)
  }

  /// Removes whatever is saved. Answers whether there was something, so a
  /// widget that already shows nothing isn't redrawn.
  @discardableResult
  static func remove() -> Bool {
    guard let query = query else { return false }
    let status = SecItemDelete(query as CFDictionary)
    return status != errSecItemNotFound && succeeded(status, "removing")
  }

  /// Saves [track]. Answers whether it did. A failure is logged by its code
  /// only.
  static func save(_ track: WidgetTrack) -> Bool {
    guard let query = query else {
      logger.error("No keychain group to save the track in")
      return false
    }
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    guard let data = try? encoder.encode(track) else {
      logger.error("The track couldn't be encoded")
      return false
    }
    let values: [CFString: Any] = [
      kSecValueData: data,
      kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
    ]
    var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil)
    }
    return succeeded(status, "saving")
  }

  private static func succeeded(_ status: OSStatus, _ action: String) -> Bool {
    if status != errSecSuccess {
      logger.error("Failed \(action, privacy: .public) the track: \(status, privacy: .public)")
    }
    return status == errSecSuccess
  }
}
