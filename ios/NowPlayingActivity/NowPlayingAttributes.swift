import ActivityKit
import Foundation

/// What Rotor's Live Activity shows: the track Spotify is playing.
///
/// Built into both the app, which starts and updates the activity, and the
/// widget extension, which draws it. ActivityKit caps the encoded content
/// state at 4 KB, so the cover art travels as a small JPEG thumbnail and
/// `NowPlayingActivityBridge` trims the content to fit before each request.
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

    /// The Spotify URI of the track, for the link to Spotify, if known.
    var trackUri: String?

    /// Whether the play/pause and next buttons show. They only work while
    /// Rotor runs in the background, so without the keepalive they're
    /// hidden and a tap on the activity opens Rotor instead.
    var controlsEnabled: Bool

    /// Whether Rotor plays it itself. Then the lock screen shows the little
    /// player. Nil in an activity from an older version of Rotor.
    var playsHere: Bool?

    /// When the track would have started, had it played without pauses.
    /// Timers count from here, so the progress moves without updates.
    var startDate: Date { positionDate.addingTimeInterval(-position) }

    /// When the track ends if it keeps playing.
    var endDate: Date { startDate.addingTimeInterval(max(duration, position)) }
  }
}
