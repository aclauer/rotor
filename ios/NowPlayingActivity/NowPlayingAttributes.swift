import ActivityKit
import Foundation

/// What Rotor's Live Activity shows: the track Spotify is playing.
///
/// Built into both the app, which starts and updates the activity, and the
/// widget extension, which draws it. ActivityKit caps the encoded content
/// state at 4 KB, so the cover art travels as a small JPEG thumbnail (see
/// `NowPlayingActivityBridge.artworkByteLimit`).
struct NowPlayingAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var title: String

    /// The artist, or for an episode, the show.
    var artist: String
    var album: String

    /// The track's length, in seconds.
    var duration: TimeInterval

    /// How far into the track playback was, in seconds, at [positionDate].
    var position: TimeInterval
    var positionDate: Date
    var isPaused: Bool

    /// The cover art as a JPEG thumbnail, or nil when there is none yet.
    var artwork: Data?

    /// When the track would have started, had it played without pauses.
    /// Timers count from here, so the progress moves without updates.
    var startDate: Date { positionDate.addingTimeInterval(-position) }

    /// When the track ends if it keeps playing.
    var endDate: Date { startDate.addingTimeInterval(max(duration, position)) }
  }
}
