import Foundation

/// A small random generator that gives the same sequence for the same seed on every device and
/// iOS version, which Swift's own `shuffled()` doesn't promise.
struct SeededGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Deals are identified by a seed, so the same one can be replayed or given to everybody on the same day.
enum Deals {
    static func deal(seed: UInt64) -> GameState {
        var generator = SeededGenerator(seed: seed)
        var deck = Card.standardDeck()
        for index in stride(from: deck.count - 1, to: 0, by: -1) {
            deck.swapAt(index, Int(generator.next() % UInt64(index + 1)))
        }
        var state = GameState.newDeal(deck: deck)
        state.seed = seed
        return state
    }

    /// The first deal, counting up from `seed`, that has a known solution under `settings`.
    static func winnable(from seed: UInt64, settings: GameSettings, solver: KlondikeSolver = KlondikeSolver()) -> GameState {
        // Most shuffles are solved on the first tries; the cap only guards against never returning.
        for offset in 0..<200 {
            let state = deal(seed: seed &+ UInt64(offset))
            if solver.solve(state, settings: settings) != nil { return state }
        }
        return deal(seed: seed)
    }
}

/// Keeps the next winnable deal ready. Finding one can take a moment under the strictest rules,
/// so it happens in the background while the current game is being played.
@MainActor
enum DealQueue {
    private static var ready: (settings: GameSettings, seed: UInt64)?
    private static var search: Task<Void, Never>?

    /// A new deal for `settings`, from the one prepared earlier if the rules are still the same.
    static func next(_ settings: GameSettings) -> GameState {
        defer { prepare(settings) }
        if let ready, ready.settings == settings {
            Self.ready = nil
            return Deals.deal(seed: ready.seed)
        }
        return find(settings)
    }

    static func prepare(_ settings: GameSettings) {
        guard settings.winnableOnly, ready?.settings != settings else { return }
        search?.cancel()
        search = Task {
            let seed = await Task.detached(priority: .utility) { find(settings).seed }.value
            guard !Task.isCancelled, let seed else { return }
            ready = (settings, seed)
        }
    }

    private nonisolated static func find(_ settings: GameSettings) -> GameState {
        let seed = UInt64.random(in: 0...UInt64.max)
        return settings.winnableOnly ? Deals.winnable(from: seed, settings: settings) : Deals.deal(seed: seed)
    }
}
