import Foundation

/// Cycles through find-in-session matches. Each message can hold several matches; the position
/// steps through every individual match and wraps at both ends.
public struct FindInSessionState: Sendable, Hashable {
    public private(set) var matches: [SessionSearchMatch] = []
    /// Zero-based index across all individual matches.
    public private(set) var position = 0

    public init(matches: [SessionSearchMatch] = []) {
        self.matches = matches
    }

    public var total: Int {
        matches.reduce(0) { $0 + max($1.matchCount, 0) }
    }

    /// Replaces the matches and returns to the first one.
    public mutating func update(_ matches: [SessionSearchMatch]) {
        self.matches = matches
        position = 0
    }

    public mutating func next() {
        guard total > 0 else { return }
        position = (position + 1) % total
    }

    public mutating func previous() {
        guard total > 0 else { return }
        position = (position - 1 + total) % total
    }

    /// The message holding the current match.
    public var currentItemID: String? {
        var remaining = position
        for match in matches where match.matchCount > 0 {
            if remaining < match.matchCount { return match.itemID }
            remaining -= match.matchCount
        }
        return nil
    }

    /// "2 of 5", or "No results" once a query has no matches.
    public var label: String {
        total == 0 ? "No results" : "\(position + 1) of \(total)"
    }
}
