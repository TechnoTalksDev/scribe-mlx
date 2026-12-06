import Foundation

/// Where the current dictation is. Drives the overlay and the menu bar icon.
enum SessionPhase: Equatable {
    case idle
    case recording
    case finalizing
    case cleaning
    case inserting
    case done
    case message(String)  // an error, or "Copied" when pasting wasn't possible; shown for 2 s
}
