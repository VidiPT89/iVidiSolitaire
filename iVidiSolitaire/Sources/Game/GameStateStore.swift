import Foundation

/// Which game is on the table. The daily challenge is saved apart, so playing it never costs the
/// player the game they had in progress.
enum GameSlot: Equatable {
    case main
    case daily(day: String)

    fileprivate var suffix: String { self == .main ? "" : ".daily" }
}

/// Persists the in-progress game, its undo history and the settings so the app can resume
/// exactly where the player left off.
enum GameStateStore {
    /// Swapped for an isolated suite in tests so they never touch the real saved game.
    nonisolated(unsafe) static var defaults: UserDefaults = .standard

    private static let stateKey = "iVidiSolitaire.savedState"
    private static let historyKey = "iVidiSolitaire.undoHistory"
    private static let dailyDayKey = "iVidiSolitaire.savedDailyDay"
    private static let settingsKey = "iVidiSolitaire.savedSettings"

    /// How many undo steps survive the app being closed.
    static let savedHistoryLimit = 100

    private struct SavedHistory: Codable {
        let state: GameState
        let history: [GameState]
    }

    static func loadState(_ slot: GameSlot = .main) -> GameState? {
        if case .daily(let day) = slot, savedDailyDay != day { return nil }
        return load(GameState.self, stateKey + slot.suffix)
    }

    static func saveState(_ state: GameState, _ slot: GameSlot = .main) {
        if case .daily(let day) = slot { savedDailyDay = day }
        save(state, stateKey + slot.suffix)
    }

    static func clearState(_ slot: GameSlot = .main) {
        defaults.removeObject(forKey: stateKey + slot.suffix)
        defaults.removeObject(forKey: historyKey + slot.suffix)
        if slot != .main { savedDailyDay = nil }
    }

    /// The day the saved daily challenge belongs to.
    private(set) static var savedDailyDay: String? {
        get { defaults.string(forKey: dailyDayKey) }
        set { defaults.set(newValue, forKey: dailyDayKey) }
    }

    /// The undo history saved alongside `state`. It's only handed back if it was saved for
    /// exactly this board, so a stale history can never rewind into a different game.
    static func loadHistory(for state: GameState, _ slot: GameSlot = .main) -> [GameState] {
        guard let saved = load(SavedHistory.self, historyKey + slot.suffix), saved.state == state else { return [] }
        return saved.history
    }

    static func saveHistory(_ history: [GameState], for state: GameState, _ slot: GameSlot = .main) {
        save(SavedHistory(state: state, history: Array(history.suffix(savedHistoryLimit))), historyKey + slot.suffix)
    }

    static func loadSettings() -> GameSettings? { load(GameSettings.self, settingsKey) }

    static func saveSettings(_ settings: GameSettings) { save(settings, settingsKey) }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func save<T: Encodable>(_ value: T, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }
}
