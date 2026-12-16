import Foundation

/// One deal a day, the same for everybody and always winnable. It's always played turning one card
/// with unlimited passes, whatever the player's own settings are.
enum DailyChallenge {
    static let settings = GameSettings()
    /// The oldest day that can be played.
    static let firstDay = "2026-01-01"

    private static let key = "iVidiSolitaire.dailyResults"

    /// Days are Gregorian "yyyy-MM-dd" in the player's own time zone, whatever calendar the device uses.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = Calendar.current.firstWeekday
        return calendar
    }

    static func day(for date: Date = Date()) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func date(of day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        // Midday, so a daylight-saving change can never push it into another day.
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    static func deal(for day: String) -> GameState {
        let number = UInt64(day.filter(\.isNumber)) ?? 0
        var generator = SeededGenerator(seed: number)
        return Deals.winnable(from: generator.next(), settings: settings)
    }

    // MARK: - Results

    /// Best time in seconds for each day already won.
    static func results() -> [String: Int] {
        GameStateStore.defaults.dictionary(forKey: key) as? [String: Int] ?? [:]
    }

    static func record(_ seconds: Int, for day: String) {
        var all = results()
        all[day] = min(all[day] ?? .max, seconds)
        GameStateStore.defaults.set(all, forKey: key)
    }

    /// Days won in a row, ending today, or yesterday while today's is still to play.
    static func streak(in results: [String: Int] = results(), today: Date = Date()) -> Int {
        func previous(_ date: Date) -> Date { calendar.date(byAdding: .day, value: -1, to: date)! }
        var date = self.date(of: day(for: today))!
        if results[day(for: date)] == nil { date = previous(date) }
        var count = 0
        while results[day(for: date)] != nil {
            count += 1
            date = previous(date)
        }
        return count
    }
}
