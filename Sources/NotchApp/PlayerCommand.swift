import Foundation

/// A control pressed in the notch, and what to say when the player doesn't carry it out.
enum PlayerCommand: String {
    case play, pause
    case next = "skip"
    case previous = "go back"
    case seek
    case jump = "play that song"

    /// `player` is who was asked: a Sonos room, or Spotify.
    func failureMessage(player: String, error: Error) -> String {
        let reason: String
        switch (error as? URLError)?.code {
        case .timedOut, .cannotConnectToHost, .networkConnectionLost: reason = "\(player) didn't respond"
        default: reason = error.localizedDescription
        }
        return "Couldn't \(rawValue): \(reason)"
    }
}
