import Foundation

/// What one source currently reports.
struct MediaSnapshot {
    var title: String
    var artist: String
    var isPlaying: Bool
    var artworkURL: String
    /// Seconds; nil when the source can't say.
    var position: Double?
    var duration: Double
    /// Shown under the artist: "Spotify · Kitchen", "Sonos · Family Room", "Music".
    var label: String
    /// The Spotify Connect device playing, when the account reports one. A Sonos room's name
    /// when the session is on the speakers, which is what lets the speakers panel open for it.
    var device: String = ""
    /// The speaker that has stopped answering, when this is its last reading rather than a live one.
    var unresponsiveSpeaker: String?
}

enum MediaSourceKind {
    case spotifyAPI
    case sonos
    case local
}

extension MediaSnapshot {
    /// Playing, and heard from just now rather than held from a speaker that went silent.
    var isLive: Bool { isPlaying && unresponsiveSpeaker == nil }
}

enum MediaSelection {
    /// The source to show: one really playing, else a silent speaker's held track, else a paused
    /// one. Ties go to the account, then the speakers, then this Mac.
    static func choose(spotify: MediaSnapshot?, sonos: MediaSnapshot?, local: MediaSnapshot?) -> (kind: MediaSourceKind, snapshot: MediaSnapshot)? {
        var candidates: [(MediaSourceKind, MediaSnapshot?)] = [(.spotifyAPI, spotify), (.sonos, sonos), (.local, local)]
        // A queue started on the speakers through the account linked in the Sonos app is
        // reported by the account too. Both are right; the speakers are the one with the
        // queue, the rooms and the volumes, so they are what's shown.
        if let sonos, let spotify, sonos.title == spotify.title, sonos.isPlaying == spotify.isPlaying {
            candidates.swapAt(0, 1)
        }
        let available = candidates.compactMap { kind, snapshot in snapshot.map { (kind: kind, snapshot: $0) } }
        return available.first { $0.snapshot.isLive } ?? available.first { $0.snapshot.isPlaying } ?? available.first
    }
}
