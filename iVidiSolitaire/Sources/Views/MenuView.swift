import SwiftUI

struct MenuView: View {
    @EnvironmentObject var appSettings: AppSettingsStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @State private var showStats = false
    @State private var hasResumableGame = false
    @State private var standaloneSettings = GameStateStore.loadSettings() ?? GameSettings()
    @State private var fanned = false
    @State private var path: [Route] = []
    @State private var confirmNewGame = false
    @State private var dailyResults = DailyChallenge.results()
    @State private var today = DailyChallenge.day()

    /// iPad: there's room for bigger buttons and logo.
    private var isLarge: Bool { horizontalSize == .regular && verticalSize == .regular }
    private var lang: AppLanguage { appSettings.language }
    private var theme: TableTheme { appSettings.tableTheme }
    private var textColor: Color { theme.textColor(colorScheme) }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                TableBackground(theme: theme, scheme: colorScheme).equatable()

                GeometryReader { geo in
                    let landscape = geo.size.width > geo.size.height * 1.2 && geo.size.height < 600
                    ScrollView {
                        content(landscape: landscape, height: geo.size.height)
                            .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .environment(\.colorScheme, theme.surfaceScheme(colorScheme))
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .board(let startFresh):
                    BoardView(startFresh: startFresh)
                case .academy:
                    AcademyView()
                case .daily:
                    DailyView { path.append(.dailyBoard(day: $0)) }
                case .dailyBoard(let day):
                    BoardView(slot: .daily(day: day))
                }
            }
            .confirmationDialog(L10n.t(.newGameConfirm, lang), isPresented: $confirmNewGame, titleVisibility: .visible) {
                Button(L10n.t(.newGame, lang), role: .destructive) { path.append(.board(startFresh: true)) }
                Button(L10n.t(.cancel, lang), role: .cancel) {}
            } message: {
                if GameStateStore.loadState()?.isReplay != true { Text(L10n.t(.newGameConfirmMessage, lang)) }
            }
            .onAppear {
                hasResumableGame = GameStateStore.loadState().map { $0.isInProgress } ?? false
                dailyResults = DailyChallenge.results()
                today = DailyChallenge.day()
                standaloneSettings = GameStateStore.loadSettings() ?? GameSettings()
                DealQueue.prepare(standaloneSettings)
                withAnimation(reduceMotion ? nil : .spring(response: 0.7, dampingFraction: 0.7).delay(0.1)) { fanned = true }
                GameCenter.shared.isMenuVisible = true
            }
            .onChange(of: scenePhase) { _, phase in
                // Left open overnight, today is another day.
                if phase == .active {
                    dailyResults = DailyChallenge.results()
                    today = DailyChallenge.day()
                }
            }
            .onDisappear {
                fanned = false
                GameCenter.shared.isMenuVisible = false
            }
            .onChange(of: showSettings || showStats) { _, covered in GameCenter.shared.isMenuCovered = covered }
            .sheet(isPresented: $showSettings) {
                SettingsView(gameSettings: $standaloneSettings).environmentObject(appSettings)
            }
            .sheet(isPresented: $showStats) {
                StatsView().environmentObject(appSettings)
            }
            .onChange(of: standaloneSettings) { _, newValue in
                GameStateStore.saveSettings(newValue)
                DealQueue.prepare(newValue)
            }
        }
        .tint(Theme.ember)
    }

    @ViewBuilder
    private func content(landscape: Bool, height: CGFloat) -> some View {
        if landscape {
            HStack(spacing: 24) {
                VStack(spacing: 14) {
                    logo(size: min(200, height * 0.5))
                    credits
                }
                buttons
            }
            .padding(.vertical, 12)
        } else {
            VStack(spacing: 18) {
                Spacer(minLength: 12)
                logo(size: min(isLarge ? 340 : 230, height * 0.27))
                Spacer(minLength: 12)
                buttons
                Spacer(minLength: 12)
                credits.padding(.bottom, 20)
            }
        }
    }

    private func logo(size: CGFloat) -> some View {
        AppLogo(size: size)
            .scaleEffect(fanned || reduceMotion ? 1 : 0.92)
            .opacity(fanned ? 1 : 0.6)
    }

    private var buttons: some View {
        VStack(spacing: 12) {
            if hasResumableGame {
                NavigationLink(value: Route.board(startFresh: false)) {
                    menuButton(L10n.t(.continueGame, lang), icon: "play.fill", primary: true)
                }
            }
            Button {
                if hasResumableGame { confirmNewGame = true } else { path.append(.board(startFresh: true)) }
            } label: {
                menuButton(L10n.t(.newGame, lang), icon: "plus.rectangle.on.rectangle", primary: !hasResumableGame)
            }
            NavigationLink(value: Route.daily) { dailyButton }
            NavigationLink(value: Route.academy) { academyButton }
            HStack(spacing: 12) {
                Button { showStats = true } label: {
                    menuButton(L10n.t(.stats, lang), icon: "chart.bar.fill", primary: false)
                }
                Button { showSettings = true } label: {
                    menuButton(L10n.t(.settings, lang), icon: "gearshape.fill", primary: false)
                }
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: isLarge ? 540 : 420)
        .dynamicTypeSize(isLarge ? DynamicTypeSize.xLarge... : DynamicTypeSize.xSmall...)
        .padding(.horizontal, 28)
    }

    private var credits: some View {
        VStack(spacing: 4) {
            Text(L10n.t(.developedBy, lang)).font(.caption.weight(.semibold))
            HStack(spacing: 12) {
                Link("ividi.dev", destination: URL(string: "https://ividi.dev/")!)
                Link("github.com/VidiPT89", destination: URL(string: "https://github.com/VidiPT89/")!)
            }
            .font(.caption2)
        }
        .foregroundStyle(textColor.opacity(0.7))
        .tint(theme.isLight(colorScheme) ? Theme.ember : Theme.gold)
        .padding(.bottom, 20)
    }

    private var dailyButton: some View {
        let done = dailyResults[today] != nil
        return featureRow(
            icon: done ? "checkmark.seal.fill" : "calendar",
            title: L10n.t(.daily, lang),
            subtitle: L10n.t(done ? .dailyDoneToday : .dailySubtitle, lang)
        )
    }

    private var academyButton: some View {
        featureRow(
            icon: "graduationcap.fill",
            title: L10n.t(.academy, lang),
            subtitle: L10n.format(.lessonsDone, lang, AcademyProgress.completedLessons(), Academy.lessons.count)
        )
    }

    private func featureRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Theme.accentGradient)
                .frame(minWidth: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .opacity(0.7)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).opacity(0.5)
        }
        .foregroundStyle(textColor)
        .padding(.vertical, 12)
        .padding(.horizontal, 18)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.ember.opacity(0.45), lineWidth: 1))
        .contentShape(Rectangle())
    }

    private func menuButton(_ title: String, icon: String, primary: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
            Text(title).font(.headline)
            if primary { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: primary ? .leading : .center)
        .padding(.vertical, 16)
        .padding(.horizontal, 18)
        .foregroundStyle(primary ? .white : textColor)
        .background {
            if primary {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.accentGradient)
                    .shadow(color: Theme.ember.opacity(0.35), radius: 10, y: 4)
            } else {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial)
            }
        }
        .contentShape(Rectangle())
    }
}

private enum Route: Hashable {
    case board(startFresh: Bool)
    case academy
    case daily
    case dailyBoard(day: String)
}
