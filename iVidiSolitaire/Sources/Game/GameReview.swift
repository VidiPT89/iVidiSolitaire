import Foundation

/// Finds where a game slipped away: the latest position, among the ones played, that can still be won.
struct TurningPoint {
    let index: Int
    /// A sequence that wins from there.
    let solution: [PlayerAction]

    /// Once a game can't be won it stays that way, so the last winnable position can be found by
    /// halving the history. The solver may miss a win, so this is a position that can be won for
    /// certain, though a later one might be too.
    static func find(in positions: [GameState], settings: GameSettings, solver: KlondikeSolver = KlondikeSolver(nodeLimit: 8_000)) -> TurningPoint? {
        guard let current = positions.last else { return nil }
        if let solution = solver.solve(current, settings: settings) {
            return TurningPoint(index: positions.count - 1, solution: solution)
        }
        var best: TurningPoint?
        var low = 0, high = positions.count - 2
        while low <= high {
            let middle = (low + high) / 2
            if let solution = solver.solve(positions[middle], settings: settings) {
                best = TurningPoint(index: middle, solution: solution)
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        // The solver may have missed a win halfway; the first position is the last resort.
        if best == nil, let first = positions.first, let solution = solver.solve(first, settings: settings) {
            best = TurningPoint(index: 0, solution: solution)
        }
        return best
    }
}

extension Array where Element == GameState {
    /// Where the current run of moves begins. Restarting or going back for a review jumps to an earlier
    /// position, and what came before the jump says nothing about the game being played now.
    var currentRunStart: Int {
        indices.dropFirst().last { self[$0].moves <= self[$0 - 1].moves } ?? 0
    }
}

/// Remembers which lessons the coach's recent warnings belong to, so the Academy can suggest one.
enum CoachLog {
    private static let key = "iVidiSolitaire.coachWarnings"
    private static let limit = 40
    /// Warnings about the same lesson before it's worth suggesting.
    static let threshold = 3

    private static var recent: [String] {
        get { GameStateStore.defaults.stringArray(forKey: key) ?? [] }
        set { GameStateStore.defaults.set(newValue, forKey: key) }
    }

    static func record(_ lessonID: String) { recent = Array((recent + [lessonID]).suffix(limit)) }

    /// Practising a lesson starts its count again.
    static func clear(_ lessonID: String) { recent.removeAll { $0 == lessonID } }

    /// The lesson behind most of the recent warnings, and how many there were.
    static func suggestion() -> (lesson: Lesson, count: Int)? {
        let counts = Dictionary(grouping: recent, by: { $0 }).mapValues(\.count)
        return Academy.lessons
            .map { (lesson: $0, count: counts[$0.id] ?? 0) }
            .max { $0.count < $1.count }
            .flatMap { $0.count >= threshold ? $0 : nil }
    }
}
