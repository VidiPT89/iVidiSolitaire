import StoreKit
import SwiftUI

/// Everything the board needs to run an Academy exercise instead of a game.
struct PracticeConfig {
    let exercise: Exercise
    let lessonTitle: LocalizedText
    let step: Int
    let total: Int
    /// Called with the stars earned when the player moves on.
    let onNext: (Int) -> Void
    let onClose: () -> Void
}

struct BoardView: View {
    @StateObject private var game: GameModel
    @EnvironmentObject var appSettings: AppSettingsStore
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview
    @State private var showSettings = false
    @State private var showStats = false
    @State private var confirmNewGame = false
    @State private var pileFrames: [PileKind: CGRect] = [:]
    @State private var tableauHeight: CGFloat = 320
    @State private var dragPreview: DragPreview?
    @State private var dropTarget: PileKind?

    private let practice: PracticeConfig?

    init(slot: GameSlot = .main, startFresh: Bool = false) {
        _game = StateObject(wrappedValue: GameModel(slot: slot, startFresh: startFresh))
        practice = nil
    }

    /// Runs an existing model (used by the store screenshot tests to show a prepared moment).
    init(game: GameModel, practice: PracticeConfig? = nil) {
        _game = StateObject(wrappedValue: game)
        self.practice = practice
    }

    init(practice: PracticeConfig) {
        _game = StateObject(wrappedValue: GameModel(exercise: practice.exercise))
        self.practice = practice
    }

    private var lang: AppLanguage { appSettings.language }
    private var theme: TableTheme { appSettings.tableTheme }
    private var textColor: Color { theme.textColor(systemScheme) }
    private var boardScheme: ColorScheme { theme.surfaceScheme(systemScheme) }

    private let horizontalPadding: CGFloat = 8
    private let columnSpacing: CGFloat = 5
    private let tapMoveThreshold: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height * 1.2
            let metrics = cardMetrics(for: geo.size, landscape: landscape)
            let layout = BoardLayout(
                metrics: metrics,
                tableauHeight: tableauHeight,
                drawThree: game.rules.drawMode == .drawThree,
                leftHanded: appSettings.leftHanded
            )

            ZStack {
                TableBackground(theme: theme, scheme: systemScheme).equatable()

                if let practice {
                    if landscape {
                        VStack(spacing: 6) {
                            practiceHeader(practice)
                            HStack(alignment: .top, spacing: 12) {
                                board(layout: layout).frame(maxWidth: .infinity)
                                practicePanel(practice).frame(width: 260)
                            }
                            .padding(.horizontal, 8)
                        }
                        .padding(.top, 4)
                    } else {
                        VStack(spacing: 12) {
                            practiceHeader(practice)
                            board(layout: layout)
                            practicePanel(practice)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 4)
                        }
                        .padding(.top, 8)
                    }
                } else if landscape {
                    VStack(spacing: 6) {
                        header
                        HStack(alignment: .top, spacing: 12) {
                            if appSettings.leftHanded { verticalToolbar }
                            board(layout: layout)
                                .frame(maxWidth: .infinity)
                                .overlay(alignment: .bottom) { bottomNotice.padding(.bottom, 8) }
                            if !appSettings.leftHanded { verticalToolbar }
                        }
                        .padding(.horizontal, 8)
                    }
                    .padding(.top, 4)
                } else {
                    VStack(spacing: 12) {
                        header
                        board(layout: layout)
                            .overlay(alignment: .bottom) { bottomNotice }
                        toolbar
                    }
                    .padding(.top, 8)
                }

                FlightLayer(flights: Array(game.flights.values), layout: layout, frames: pileFrames)

                if let dragPreview {
                    DragPreviewOverlay(preview: dragPreview)
                }
            }
            .coordinateSpace(name: "board")
            .onPreferenceChange(PileFramePreferenceKey.self) { pileFrames = $0 }
            .environment(\.colorScheme, boardScheme)
            .environment(\.cardBackStyle, appSettings.cardBack)
            .environment(\.fourColorDeck, appSettings.fourColors)
            .environment(\.appLanguage, lang)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                game.resume()
            } else {
                // The system can take a touch away without ending the drag.
                dragPreview = nil
                dropTarget = nil
                game.pause()
            }
        }
        .onChange(of: game.coachTip) { _, tip in
            guard let tip else { return }
            var text = L10n.coachText(tip.kind, lang)
            if case .hint = tip.kind, let destination = game.hint?.destination { text += " " + L10n.pileName(destination, lang) }
            AccessibilityNotification.Announcement(text).post()
        }
        .task(id: game.winResult) { await askForReviewIfDeserved() }
        .onDisappear { game.pause() }
        .onAppear { game.resume() }
        .sheet(isPresented: $showSettings) {
            SettingsView(gameSettings: $game.settings).environmentObject(appSettings)
        }
        .sheet(isPresented: $showStats) {
            StatsView().environmentObject(appSettings)
        }
        .confirmationDialog(
            L10n.t(game.isDaily ? .daily : .newGameConfirm, lang),
            isPresented: $confirmNewGame,
            titleVisibility: .visible
        ) {
            if game.canRestart {
                Button(L10n.t(.restart, lang)) { game.restart() }
            }
            Button(L10n.t(.review, lang)) { game.startReview() }
            if !game.isDaily {
                Button(L10n.t(.newGame, lang), role: .destructive) { game.newGame() }
            }
            Button(L10n.t(.cancel, lang), role: .cancel) {}
        } message: {
            if !game.isDaily && !game.state.isReplay { Text(L10n.t(.newGameConfirmMessage, lang)) }
        }
        .overlay {
            if let result = game.winResult {
                WinOverlay(
                    result: result,
                    daily: dailyDay,
                    onPlayAgain: { game.newGame() },
                    onReplay: game.state.seed == nil ? nil : { game.replay() },
                    onMenu: { dismiss() }
                )
                    .environmentObject(appSettings)
                    .transition(.opacity)
            }
        }
    }

    private var dailyDay: String? {
        if case .daily(let day) = game.slot { return day }
        return nil
    }

    /// Asks for an App Store rating once per version, after a few wins and once the celebration has been seen.
    private func askForReviewIfDeserved() async {
        guard game.winResult != nil, StatsStore().load().gamesWon >= 3,
              let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              GameStateStore.defaults.string(forKey: "iVidiSolitaire.reviewAskedVersion") != version else { return }
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        guard !Task.isCancelled, game.winResult != nil else { return }
        GameStateStore.defaults.set(version, forKey: "iVidiSolitaire.reviewAskedVersion")
        requestReview()
    }

    // MARK: - Sizing

    private func cardMetrics(for size: CGSize, landscape: Bool) -> CardMetrics {
        let toolbarWidth: CGFloat = landscape ? 84 : 0
        let byWidth = (size.width - toolbarWidth - horizontalPadding * 2 - columnSpacing * 6) / 7
        // Leave room for the header/toolbar and roughly two and a half cards of tableau below the top row.
        let byHeight = landscape
            ? (size.height - 70) / (CardMetrics.aspect * 3.3)
            : (size.height - 190) / (CardMetrics.aspect * 3.0)
        return CardMetrics(width: max(32, min(byWidth, byHeight, 124)))
    }

    // MARK: - Board

    private func board(layout: BoardLayout) -> some View {
        let context = PileContext(
            layout: layout,
            draggedIDs: Set(dragPreview?.cards.map(\.id) ?? []),
            dropTarget: dropTarget,
            textColor: textColor,
            cardGesture: { card, source in cardGesture(card: card, source: source, layout: layout) }
        )
        let boardWidth = layout.metrics.width * 7 + columnSpacing * 6

        return VStack(spacing: layout.metrics.width * 0.28) {
            HStack(alignment: .top, spacing: columnSpacing) {
                if appSettings.leftHanded {
                    foundations(context)
                    Spacer(minLength: 0)
                    WasteView(game: game, context: context)
                    StockView(game: game, context: context)
                } else {
                    StockView(game: game, context: context)
                    WasteView(game: game, context: context)
                    Spacer(minLength: 0)
                    foundations(context)
                }
            }
            .zIndex(1)

            HStack(alignment: .top, spacing: columnSpacing) {
                ForEach(0..<7, id: \.self) { column in
                    TableauColumnView(game: game, column: column, context: context)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { tableauHeight = geo.size.height }
                        .onChange(of: geo.size.height) { _, height in tableauHeight = height }
                }
            )
        }
        .frame(width: boardWidth)
        .padding(.horizontal, horizontalPadding)
    }

    private func foundations(_ context: PileContext) -> some View {
        ForEach(Suit.allCases, id: \.self) { suit in
            FoundationView(game: game, suit: suit, context: context)
        }
    }

    // MARK: - Drag & tap

    private func cardGesture(card: Card, source: PileKind, layout: BoardLayout) -> AnyGesture<DragGesture.Value> {
        AnyGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("board"))
            .onChanged { value in
                guard card.isFaceUp, !game.isAutoCompleting, !game.isReviewing else { return }
                guard dragPreview != nil || hypot(value.translation.width, value.translation.height) > tapMoveThreshold else { return }
                // Left over from a drag that was interrupted: this is another card.
                if dragPreview?.cards.first?.id != card.id { dragPreview = nil }
                if dragPreview == nil {
                    guard let run = game.state.run(startingAt: card.id, in: source),
                          let location = game.state.location(of: card.id),
                          let rect = layout.rect(for: PileSlot(pile: location.pile, index: location.index, in: game.state), frames: pileFrames)
                    else { return }
                    dragPreview = DragPreview(
                        cards: run,
                        source: source,
                        grabOffset: CGSize(width: rect.minX - value.startLocation.x, height: rect.minY - value.startLocation.y),
                        location: value.location,
                        metrics: layout.metrics
                    )
                } else {
                    dragPreview?.location = value.location
                }
                if let dragPreview {
                    dropTarget = bestDropTarget(for: dragPreview)
                }
            }
            .onEnded { value in
                defer {
                    dragPreview = nil
                    dropTarget = nil
                }
                guard card.isFaceUp else { return }
                guard let preview = dragPreview else {
                    if hypot(value.translation.width, value.translation.height) <= tapMoveThreshold {
                        game.smartMove(cardID: card.id, from: source)
                    }
                    return
                }
                let rects = preview.cardRects
                if let target = bestDropTarget(for: preview),
                   game.tryMove(cardID: preview.cards[0].id, from: preview.source, to: target, startRects: rects) {
                    return
                }
                game.flyBack(startRects: rects)
            })
    }

    /// The legal pile the dragged card overlaps most.
    private func bestDropTarget(for preview: DragPreview) -> PileKind? {
        let cardRect = preview.topCardRect
        var best: (kind: PileKind, area: CGFloat)?
        for (kind, frame) in pileFrames {
            switch kind {
            case .foundation, .tableau: break
            case .stock, .waste: continue
            }
            guard kind != preview.source,
                  game.canMove(cardID: preview.cards[0].id, from: preview.source, to: kind) else { continue }
            let overlap = frame.intersection(cardRect)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (kind, area) }
        }
        return best?.kind
    }

    // MARK: - Chrome

    private var header: some View {
        HStack(spacing: 10) {
            circleButton("chevron.left", label: L10n.t(.backToMenu, lang)) { dismiss() }
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                HUDItem(icon: "star.fill", value: "\(game.state.score)", label: L10n.t(.score, lang))
                ClockHUDItem(clock: game.clock, label: L10n.t(.time, lang))
                HUDItem(icon: "hand.draw.fill", value: "\(game.state.moves)", label: L10n.t(.moves, lang))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .layoutPriority(1)
            Spacer(minLength: 0)
            circleButton("chart.bar.fill", label: L10n.t(.stats, lang)) { showStats = true }
            circleButton("gearshape.fill", label: L10n.t(.settings, lang)) { showSettings = true }
        }
        .foregroundStyle(textColor)
        .padding(.horizontal, 12)
        // The bar has to fit the screen's width: past this size it would push the table off the edge.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func circleButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 38, height: 38)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel(label)
    }

    /// The solved/stuck banner, or else the coach's latest tip, floating over the empty space under the tableau.
    @ViewBuilder
    private var bottomNotice: some View {
        if game.isReviewing {
            HStack(spacing: 10) {
                ProgressView()
                Text(L10n.t(.reviewing, lang)).font(.footnote.weight(.semibold))
            }
            .foregroundStyle(textColor)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(.ultraThinMaterial, in: Capsule())
        } else if let tip = game.coachTip, case .review = tip.kind {
            // The answer the player asked for comes before the banner they asked it from.
            coachToast(tip)
                .id(tip.id)
        } else if game.autoCompleteAvailable || game.isStuck {
            banner
        } else if let tip = game.coachTip {
            coachToast(tip)
                .id(tip.id)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func coachToast(_ tip: CoachTip) -> some View {
        let isPraise: Bool = { if case .verdict(let v) = tip.kind { return v.isPraise } else { return false } }()
        let icon = switch tip.kind {
        case .hint: "lightbulb.fill"
        case .review: "clock.arrow.circlepath"
        case .verdict: isPraise ? "hand.thumbsup.fill" : "graduationcap.fill"
        }
        return Button { game.dismissTip() } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .font(.subheadline)
                    .foregroundStyle(isPraise ? AnyShapeStyle(Color.green) : AnyShapeStyle(Theme.accentGradient))
                Text(L10n.coachText(tip.kind, lang))
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(textColor)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
            .frame(maxWidth: 520)
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Practice

    private func practiceHeader(_ practice: PracticeConfig) -> some View {
        HStack(spacing: 10) {
            circleButton("xmark", label: L10n.t(.close, lang)) { practice.onClose() }
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                Text(practice.lessonTitle(lang))
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(L10n.format(.exerciseOf, lang, practice.step, practice.total))
                    .font(.caption)
                    .opacity(0.75)
            }
            Spacer(minLength: 0)
            Color.clear.frame(width: 38, height: 38)
        }
        .foregroundStyle(textColor)
        .padding(.horizontal, 12)
    }

    private func practicePanel(_ practice: PracticeConfig) -> some View {
        let (icon, tint, text): (String, Color, String) = switch game.practiceFeedback {
        case .correct(let explanation): ("checkmark.circle.fill", .green, explanation(lang))
        case .wrong(let reason): ("xmark.circle.fill", Color(red: 0.9, green: 0.3, blue: 0.25), reason(lang))
        case nil: ("graduationcap.fill", Theme.ember, practice.exercise.prompt(lang))
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(text)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if !game.practiceSolved {
                        Text(L10n.t(game.practiceFeedback == nil ? .yourTurn : .tryAgainHint, lang))
                            .font(.caption)
                            .opacity(0.7)
                    }
                }
                Spacer(minLength: 0)
            }
            .id(text)
            .transition(.opacity)

            HStack {
                if !game.practiceSolved {
                    Button { game.requestHint() } label: {
                        Label(L10n.t(.showAnswer, lang), systemImage: "lightbulb.fill")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.primary.opacity(0.1), in: Capsule())
                    }
                }
                Spacer(minLength: 0)
                if game.practiceSolved {
                    Button { practice.onNext(game.practiceStars) } label: {
                        HStack(spacing: 6) {
                            Text(L10n.t(practice.step == practice.total ? .finish : .next, lang))
                            Image(systemName: "arrow.right")
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Theme.accentGradient, in: Capsule())
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(textColor)
        .padding(16)
        .frame(maxWidth: 560, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .animation(.easeInOut(duration: 0.2), value: text)
    }

    @ViewBuilder
    private var banner: some View {
        if game.autoCompleteAvailable {
            suggestionBanner(
                icon: "wand.and.stars",
                text: L10n.t(.autoCompleteSuggestion, lang),
                actionTitle: L10n.t(.autoComplete, lang),
                tint: AnyShapeStyle(Theme.accentGradient)
            ) { game.autoComplete() }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if game.isStuck {
            suggestionBanner(
                icon: "exclamationmark.triangle.fill",
                text: L10n.t(.noMovesMessage, lang),
                actionTitle: L10n.t(.review, lang),
                tint: AnyShapeStyle(Color(red: 0.75, green: 0.18, blue: 0.15))
            ) { game.startReview() }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private struct BarItem {
        let icon: String
        let title: String
        let shortcut: KeyboardShortcut
        var disabled = false
        var highlighted = false
        let action: () -> Void
    }

    private var toolbarItems: [BarItem] {
        let busy = game.isAutoCompleting || game.isReviewing
        return [
            BarItem(icon: "arrow.uturn.backward", title: L10n.t(.undo, lang), shortcut: KeyboardShortcut("z"),
                        disabled: !game.canUndo) { game.undo() },
            BarItem(icon: "lightbulb.fill", title: L10n.t(.hint, lang), shortcut: KeyboardShortcut("h", modifiers: []),
                        disabled: busy) { game.requestHint() },
            BarItem(icon: "wand.and.stars", title: L10n.t(.autoComplete, lang), shortcut: KeyboardShortcut("f", modifiers: []),
                        disabled: !game.autoCompleteAvailable, highlighted: game.autoCompleteAvailable) { game.autoComplete() },
            game.isDaily
                ? BarItem(icon: "arrow.counterclockwise", title: L10n.t(.restartShort, lang), shortcut: KeyboardShortcut("n"),
                              disabled: !game.canRestart) { confirmNewGame = true }
                : BarItem(icon: "plus.rectangle.on.rectangle", title: L10n.t(.newGame, lang), shortcut: KeyboardShortcut("n"),
                              disabled: busy) { requestNewGame() },
        ]
    }

    /// The space bar turns the stock on a hardware keyboard.
    private var drawShortcut: some View {
        Button("") { game.drawFromStock() }
            .keyboardShortcut(.space, modifiers: [])
            .opacity(0)
            .accessibilityHidden(true)
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            ForEach(Array(toolbarItems.enumerated()), id: \.offset) { _, item in
                toolbarButton(item)
                    .frame(maxWidth: .infinity)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .background(drawShortcut)
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    private var verticalToolbar: some View {
        VStack(spacing: 14) {
            ForEach(Array(toolbarItems.enumerated()), id: \.offset) { _, item in
                toolbarButton(item)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(width: 76)
        .background(drawShortcut)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func toolbarButton(_ item: BarItem) -> some View {
        Button(action: item.action) {
            VStack(spacing: 4) {
                Image(systemName: item.icon)
                    .font(.system(size: 19, weight: .semibold))
                    .symbolEffect(.pulse, isActive: item.highlighted)
                Text(item.title)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(item.highlighted ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(textColor.opacity(item.disabled ? 0.3 : 1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(item.shortcut)
        .disabled(item.disabled)
    }

    private func suggestionBanner(icon: String, text: String, actionTitle: String, tint: AnyShapeStyle, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
            Text(text).font(.footnote.weight(.semibold))
            Spacer(minLength: 4)
            Button(action: action) {
                Text(actionTitle)
                    .font(.footnote.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.22), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
        .frame(maxWidth: 520)
        .padding(.horizontal, 16)
    }

    private func requestNewGame() {
        if game.state.isInProgress {
            confirmNewGame = true
        } else {
            game.newGame()
        }
    }
}

private struct HUDItem: View {
    let icon: String
    let value: String
    let label: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(Theme.accentGradient)
            Text(value)
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .contentTransition(.numericText())
                .animation(.snappy, value: value)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value)")
    }
}

/// Observes only the clock, so the per-second tick redraws this label and nothing else.
private struct ClockHUDItem: View {
    @ObservedObject var clock: GameClock
    let label: String

    var body: some View {
        HUDItem(icon: "clock.fill", value: L10n.time(clock.seconds), label: label)
    }
}
