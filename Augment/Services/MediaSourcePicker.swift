import Foundation

/// Decides which player the notch shows when several are around: the one that
/// started last, unless the user picked or used another one.
struct MediaSourcePicker {
    struct Source: Equatable {
        let id: String
        let isPlaying: Bool
    }

    private(set) var chosen: String?
    private var isPinned = false
    private var wasPlaying: Set<String> = []
    /// One slow answer must not throw away the user's choice.
    private var misses = 0
    private static let missLimit = 3

    /// Switching to a player, or pressing one of its buttons, is a choice.
    mutating func pin(_ id: String) {
        chosen = id
        isPinned = true
        misses = 0
    }

    /// Returns the source to show now.
    mutating func update(_ sources: [Source], frontmost: String?) -> String? {
        let playing = sources.filter(\.isPlaying).map(\.id)
        let started = playing.filter { !wasPlaying.contains($0) }
        wasPlaying = Set(playing)

        let present = sources.contains { $0.id == chosen }
        misses = present || chosen == nil ? 0 : misses + 1
        if misses >= Self.missLimit {
            chosen = nil
            isPinned = false
            misses = 0
        }

        let chosenPlays = chosen.map(playing.contains) ?? false
        if let newest = started.first(where: { $0 == frontmost }) ?? started.last, !(isPinned && (chosenPlays || !present)) {
            chosen = newest
            isPinned = false
        } else if !isPinned, !chosenPlays, let other = playing.last {
            chosen = other
        }
        if let chosen, sources.contains(where: { $0.id == chosen }) { return chosen }
        return playing.last ?? sources.first?.id
    }
}
