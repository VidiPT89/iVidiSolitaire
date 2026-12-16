import SwiftUI

/// The daily challenge: today's deal, the streak, and a calendar of the days already won.
struct DailyView: View {
    /// Opens the board on a given day.
    let onPlay: (String) -> Void
    @EnvironmentObject var appSettings: AppSettingsStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var results = DailyChallenge.results()
    @State private var month = DailyChallenge.date(of: DailyChallenge.day())!
    @State private var today = DailyChallenge.day()
    @State private var confirmDay: String?

    private var lang: AppLanguage { appSettings.language }
    private var theme: TableTheme { appSettings.tableTheme }
    private var textColor: Color { theme.textColor(colorScheme) }
    private var calendar: Calendar { DailyChallenge.calendar }
    private var accent: Color { theme.isLight(colorScheme) ? Theme.ember : Theme.gold }

    var body: some View {
        ZStack {
            TableBackground(theme: theme, scheme: colorScheme).equatable()
            ScrollView {
                VStack(spacing: 16) {
                    summary
                    monthCard
                    Text(L10n.t(.dailyRules, lang))
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .opacity(0.75)
                }
                .foregroundStyle(textColor)
                .padding(16)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .environment(\.colorScheme, theme.surfaceScheme(colorScheme))
        }
        .navigationTitle(L10n.t(.daily, lang))
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(theme.surfaceScheme(colorScheme), for: .navigationBar)
        .onAppear(perform: refresh)
        .onChange(of: scenePhase) { _, phase in if phase == .active { refresh() } }
        .confirmationDialog(
            L10n.t(.dailyReplaceTitle, lang),
            isPresented: Binding(get: { confirmDay != nil }, set: { if !$0 { confirmDay = nil } }),
            titleVisibility: .visible,
            presenting: confirmDay
        ) { day in
            Button(L10n.t(.start, lang), role: .destructive) { onPlay(day) }
            Button(L10n.t(.cancel, lang), role: .cancel) {}
        } message: { _ in
            Text(L10n.t(.dailyReplaceMessage, lang))
        }
    }

    private func refresh() {
        results = DailyChallenge.results()
        today = DailyChallenge.day()
    }

    private var summary: some View {
        let streak = DailyChallenge.streak(in: results)
        return VStack(spacing: 14) {
            HStack(spacing: 12) {
                figure("flame.fill", "\(streak)", L10n.t(.dailyStreak, lang))
                figure("checkmark.seal.fill", "\(results.count)", L10n.t(.dailyWon, lang))
                figure("stopwatch.fill", results[today].map(L10n.time) ?? "–", L10n.t(.today, lang))
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            Button { play(today) } label: {
                Label(L10n.t(todayTitle, lang), systemImage: results[today] == nil ? "play.fill" : "arrow.counterclockwise")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var todayTitle: L10nKey {
        if hasProgress(today) { return .continueGame }
        return results[today] == nil ? .dailyPlayToday : .playAgain
    }

    private func figure(_ icon: String, _ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(Theme.accentGradient)
            Text(value).font(.title2.weight(.bold)).monospacedDigit()
            Text(label).font(.caption).opacity(0.75).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value)")
    }

    // MARK: - Calendar

    private var monthCard: some View {
        let locale = Locale(identifier: lang == .portuguese ? "pt_PT" : "en_US")
        return VStack(spacing: 12) {
            HStack {
                monthButton("chevron.left", .previousMonth, by: -1)
                Spacer()
                Text(month.formatted(Date.FormatStyle(locale: locale, calendar: calendar).month(.wide).year()).capitalizedFirst)
                    .font(.headline)
                Spacer()
                monthButton("chevron.right", .nextMonth, by: 1)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                ForEach(Array(weekdays(locale).enumerated()), id: \.offset) { _, name in
                    Text(name).font(.caption2.weight(.semibold)).opacity(0.6).accessibilityHidden(true)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day { dayCell(day, locale) } else { Color.clear.frame(height: 40) }
                }
            }
            // Seven columns can't take the largest text sizes.
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func dayCell(_ day: String, _ locale: Locale) -> some View {
        let won = results[day] != nil
        let playable = day <= today && day >= DailyChallenge.firstDay
        let date = DailyChallenge.date(of: day)!
        return Button { play(day) } label: {
            ZStack {
                if won {
                    Circle().fill(Theme.accentGradient)
                    Image(systemName: "checkmark").font(.footnote.weight(.heavy)).foregroundStyle(.white)
                } else {
                    if day == today { Circle().strokeBorder(accent, lineWidth: 2) }
                    Text("\(calendar.component(.day, from: date))")
                        .font(.subheadline.weight(day == today ? .bold : .regular))
                        .monospacedDigit()
                        .opacity(playable ? 1 : 0.3)
                }
            }
            .frame(height: 40)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!playable)
        .accessibilityLabel(date.formatted(Date.FormatStyle(locale: locale, calendar: calendar).day().month(.wide)))
        .accessibilityValue(won ? L10n.t(.dailyWon, lang) : "")
    }

    private func monthButton(_ icon: String, _ label: L10nKey, by offset: Int) -> some View {
        let target = calendar.date(byAdding: .month, value: offset, to: month)!
        let name = DailyChallenge.day(for: target).prefix(7)
        let available = name <= today.prefix(7) && name >= DailyChallenge.firstDay.prefix(7)
        return Button { month = target } label: {
            Image(systemName: icon).font(.headline).frame(width: 44, height: 44)
        }
        .tint(accent)
        .opacity(available ? 1 : 0.3)
        .disabled(!available)
        .accessibilityLabel(L10n.t(label, lang))
    }

    private func weekdays(_ locale: Locale) -> [String] {
        var localized = calendar
        localized.locale = locale
        let names = localized.shortStandaloneWeekdaySymbols.map { String($0.prefix(3)) }
        let first = calendar.firstWeekday - 1
        return Array(names[first...] + names[..<first])
    }

    /// The month's days, with empty cells so the first one lands on its weekday.
    private var cells: [String?] {
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: month))!
        let leading = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: start)!.count
        let prefix = DailyChallenge.day(for: month).prefix(8)
        return Array(repeating: nil, count: leading) + (1...count).map { prefix + String(format: "%02d", $0) }
    }

    // MARK: - Playing

    private func hasProgress(_ day: String) -> Bool {
        GameStateStore.loadState(.daily(day: day)).map { $0.isInProgress } ?? false
    }

    /// Only one challenge is kept in progress, so starting another one asks first.
    private func play(_ day: String) {
        if let saved = GameStateStore.savedDailyDay, saved != day, hasProgress(saved) {
            confirmDay = day
        } else {
            onPlay(day)
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
