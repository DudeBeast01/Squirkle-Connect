import Foundation

/// Stops the play/pause button flickering after it is tapped.
///
/// Cider confirms a tap a moment after it happens. Updates that were already on
/// their way when the button was tapped still describe the old state, so showing
/// them makes the button jump back and then forward again (pause, play, pause).
///
/// After a tap, this holds the button on what was asked for until Cider's own
/// report agrees, or a couple of seconds pass, whichever comes first.
final class PlayStateGuard {
    private var expected: Bool?
    private var deadline = Date.distantPast

    /// How long a tap is trusted over what Cider reports. Long enough for a slow
    /// start (a song still loading), short enough that a tap Cider ignored corrects itself.
    private let window: TimeInterval = 3.0

    /// The player was just told to play or pause
    func expect(_ playing: Bool) {
        expected = playing
        deadline = Date().addingTimeInterval(window)
    }

    /// The tap failed, so go back to trusting Cider
    func clear() {
        expected = nil
    }

    /// Whether a play state reported by Cider should be shown right now
    func allows(_ reported: Bool) -> Bool {
        guard let wanted = expected else { return true }

        // Cider has had long enough, so whatever it says now is the truth
        if Date() >= deadline {
            expected = nil
            return true
        }

        // Cider caught up with the tap
        if reported == wanted {
            expected = nil
            return true
        }

        // An older report, sent before Cider handled the tap
        return false
    }

    /// What a `playbackStateDidChange` state means for the button, or nil for a
    /// passing state (loading, seeking, buffering) that shouldn't change it.
    static func isPlaying(state: String) -> Bool? {
        switch state.lowercased() {
        case "playing":
            return true
        case "paused", "stopped", "ended", "completed":
            return false
        default:
            return nil
        }
    }
}
