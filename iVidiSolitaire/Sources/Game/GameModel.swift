import CoreGraphics
import Foundation
import SwiftUI

/// What the Hint button is pointing at.
struct Hint: Equatable {
    var cardIDs: Set<UUID> = []
    var destination: PileKind?
    var stock = false
}

/// A comment shown above the toolbar: the coach's view of the last move, or why the hint points where it does.
struct CoachTip: Equatable, Identifiable {
    enum Kind: Equatable {
        case verdict(CoachVerdict)
        case hint(HintReason)
        case review(ReviewResult)
    }
    let id: Int
    let kind: Kind
}

/// What looking back at the game found.
enum ReviewResult: Equatable {
    /// The board was taken back this many moves, to where the game could still be won.
    case rewound(moves: Int)
    case stillWinnable
    case notFound
}

/// How the player is doing on an Academy exercise.
enum PracticeFeedback: Equatable {
    case correct(LocalizedText)
    case wrong(LocalizedText)
}

struct WinResult: Equatable {
    let score: Int
    let seconds: Int
    let moves: Int
    let isBestTime: Bool
    let isBestScore: Bool
}

/// The game clock lives apart from `state`, so its once-a-second tick only redraws the time
/// label (not all 52 cards), and undoing a move never winds the clock back.
@MainActor
final class GameClock: ObservableObject {
    @Published var seconds = 0
}

@MainActor
final class GameModel: ObservableObject {
    @Published private(set) var state: GameState {
        didSet { if exercise == nil { GameStateStore.saveState(state, slot) } }
    }
    @Published var settings: GameSettings {
        didSet {
            if exercise == nil { GameStateStore.saveSettings(settings) }
            plan.removeAll()
            evaluate()
        }
    }
    @Published private(set) var coachTip: CoachTip?
    @Published private(set) var practiceFeedback: PracticeFeedback?
    @Published private(set) var practiceSolved = false
    @Published private(set) var hint: Hint?
    @Published private(set) var autoCompleteAvailable = false
    @Published private(set) var isAutoCompleting = false
    @Published private(set) var isStuck = false
    @Published private(set) var winResult: WinResult?
    @Published private(set) var flights: [UUID: CardFlight] = [:]
    /// Bumped per card when a tap can't go anywhere, so just that card shakes.
    @Published private(set) var shakeCounts: [UUID: Int] = [:]

    let clock = GameClock()
    /// Set when this model runs an Academy exercise: nothing is saved, timed or recorded.
    let exercise: Exercise?

    let slot: GameSlot
    /// Looking for the turning point; the board waits for the answer.
    @Published private(set) var isReviewing = false

    private var undoStack: [GameState] = []
    /// The rest of the sequence the hint is walking the player through.
    private var plan: [PlayerAction] = []
    private var loggedWarnings: [CoachVerdict] = []
    private var timer: Timer?
    private var isPaused = false
    private var winRecorded = false
    private var flightToken = 0
    private var hintTask: Task<Void, Never>?
    private var tipTask: Task<Void, Never>?
    private var reviewTask: Task<Void, Never>?
    private var tipCounter = 0
    private var practiceMistakes = 0
    private var practiceHintUsed = false
    private let statsStore = StatsStore()
    private let haptics = HapticsPlayer()
    private let sounds = SoundPlayer()

    init(settings: GameSettings? = nil, slot: GameSlot = .main, startFresh: Bool = false) {
        self.exercise = nil
        self.slot = slot
        self.settings = settings ?? GameStateStore.loadSettings() ?? GameSettings()
        let saved = GameStateStore.loadState(slot).flatMap { $0.isWon ? nil : $0 }
        if !startFresh, let saved {
            self.state = saved
            undoStack = GameStateStore.loadHistory(for: saved, slot)
            clock.seconds = saved.elapsedSeconds
            evaluate()
            if saved.moves > 0 { startTimer() }
        } else {
            self.state = saved ?? GameState()
            switch slot {
            case .main: newGame()
            case .daily(let day): start(DailyChallenge.deal(for: day), isReplay: DailyChallenge.results()[day] != nil)
            }
        }
    }

    /// Starts an Academy exercise on its prepared position.
    init(exercise: Exercise) {
        self.exercise = exercise
        self.slot = .main
        self.settings = GameSettings()
        self.state = exercise.makeState()
    }

    var canUndo: Bool { !undoStack.isEmpty && !state.isWon && !isAutoCompleting && !isReviewing }
    var isDaily: Bool { slot != .main }
    /// The rules this game is played by: the daily challenge has its own.
    var rules: GameSettings { isDaily ? DailyChallenge.settings : settings }
    var canRestart: Bool { state.seed != nil && state.moves > 0 && !state.isWon && !isAutoCompleting && !isReviewing }
    private var isLocked: Bool { isAutoCompleting || isReviewing || practiceSolved }

    /// 3 stars without mistakes or help, 2 with one slip or the answer shown, 1 otherwise.
    var practiceStars: Int {
        if practiceMistakes == 0 && !practiceHintUsed { return 3 }
        return practiceMistakes <= 1 ? 2 : 1
    }

    func isFlying(_ cardID: UUID) -> Bool { flights[cardID] != nil }

    // MARK: - Setup

    func newGame() {
        recordAbandonIfInProgress()
        let seed = UInt64.random(in: 0...UInt64.max)
        start(settings.winnableOnly ? Deals.winnable(from: seed, settings: settings) : Deals.deal(seed: seed))
    }

    /// Deals the game that was just won again. It no longer counts for records or statistics.
    func replay() {
        guard let seed = state.seed else { return newGame() }
        start(Deals.deal(seed: seed), isReplay: true)
    }

    private func start(_ deal: GameState, isReplay: Bool = false) {
        var deal = deal
        deal.isReplay = isReplay
        stopTimer()
        undoStack.removeAll()
        plan.removeAll()
        loggedWarnings.removeAll()
        dismissTip()
        winResult = nil
        winRecorded = false
        isAutoCompleting = false
        shakeCounts.removeAll()
        clock.seconds = 0
        commit(deal, sound: { $0.deal() })
    }

    /// Puts every card back where it was dealt. Like undoing everything: the clock keeps running,
    /// and it can itself be undone.
    func restart() {
        guard canRestart, let opening = openingPosition() else { return }
        plan.removeAll()
        dismissTip()
        commit(opening, recordUndo: true, sound: { $0.shuffle() })
        haptics.light()
    }

    /// The deal this game started from, built with the cards already on the table so they fly home.
    private func openingPosition() -> GameState? {
        guard let seed = state.seed else { return nil }
        let cards = Dictionary(uniqueKeysWithValues: GameState.allPiles.flatMap { state.pile($0) }.map { ($0.code, $0) })
        func same(_ card: Card) -> Card {
            guard var existing = cards[card.code] else { return card }
            existing.isFaceUp = card.isFaceUp
            return existing
        }
        var opening = Deals.deal(seed: seed)
        opening.tableau = opening.tableau.map { $0.map(same) }
        opening.stock = opening.stock.map(same)
        opening.isReplay = state.isReplay
        opening.undosUsed = state.undosUsed + 1
        return opening
    }

    // MARK: - Timer

    /// The clock starts with the first move, not the deal, so looking at a fresh board is free.
    private func startTimer() {
        guard exercise == nil, timer == nil, !isPaused, !state.isWon else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.clock.seconds += 1 }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    /// Stops the clock and saves the time played, e.g. when the app goes to the background.
    func pause() {
        isPaused = true
        reviewTask?.cancel()
        stopTimer()
        guard exercise == nil, !state.isWon else { return }
        if state.elapsedSeconds != clock.seconds {
            state.elapsedSeconds = clock.seconds
        }
        GameStateStore.saveHistory(undoStack, for: state, slot)
    }

    func resume() {
        isPaused = false
        if state.moves > 0 { startTimer() }
    }

    // MARK: - Applying changes

    /// Replaces the state in one go, so the card flights and the new board land in the same frame.
    private func commit(
        _ committed: GameState,
        startRects: [UUID: CGRect] = [:],
        stagger: Double = 0,
        recordUndo: Bool = false,
        sound: ((SoundPlayer) -> Void)? = nil
    ) {
        var newState = committed
        newState.elapsedSeconds = clock.seconds
        if recordUndo {
            undoStack.append(state)
            if undoStack.count > 300 { undoStack.removeFirst() }
        }
        let newFlights = CardFlight.diff(from: state, to: newState, startRects: startRects, stagger: stagger) {
            flightToken += 1
            return flightToken
        }
        state = newState
        // With Reduce Motion on, cards simply appear in their new place.
        if !UIAccessibility.isReduceMotionEnabled { launch(newFlights) }
        sound?(sounds)
        clearHint()
        evaluate()
        if state.moves > 0 { startTimer() }
        checkWin()
    }

    private func launch(_ newFlights: [CardFlight]) {
        guard !newFlights.isEmpty else { return }
        for flight in newFlights { flights[flight.cardID] = flight }
        let longest = newFlights.map(\.delay).max() ?? 0
        let tokens = Set(newFlights.map(\.token))
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((longest + CardFlight.duration + 0.04) * 1_000_000_000))
            guard let self else { return }
            self.flights = self.flights.filter { !tokens.contains($0.value.token) }
        }
    }

    // MARK: - Undo

    func undo() {
        guard canUndo, var previous = undoStack.popLast() else { return }
        plan.removeAll()
        dismissTip()
        winResult = nil
        previous.undosUsed = state.undosUsed + 1
        commit(previous, sound: { $0.cardPlace() })
        haptics.light()
    }

    // MARK: - Stock

    func drawFromStock() {
        guard !isLocked else { return }
        var next = state
        guard next.draw(rules) else {
            haptics.invalid()
            return
        }
        if let exercise, !exercise.answer.accepts(.draw) {
            practiceWrong(exercise.feedback(for: .draw))
            return
        }
        let before = state
        let recycled = state.stock.isEmpty
        commit(next, stagger: recycled ? 0 : 0.06, recordUndo: true, sound: { recycled ? $0.shuffle() : $0.cardFlip() })
        haptics.light()
        afterPlayerAction(.draw, on: before)
    }

    // MARK: - Moves

    func canMove(cardID: UUID, from source: PileKind, to destination: PileKind) -> Bool {
        state.canMove(cardID: cardID, from: source, to: destination)
    }

    /// Moves a card (or the run starting at it). `startRects` are where the dragged cards
    /// were released, so they fly from the finger to their slot instead of from their old pile.
    @discardableResult
    func tryMove(cardID: UUID, from source: PileKind, to destination: PileKind, startRects: [UUID: CGRect] = [:]) -> Bool {
        guard !isLocked else { return false }
        let move = Move(cardID: cardID, source: source, destination: destination)
        var next = state
        guard next.apply(move) else { return false }
        if let exercise, let attempt = exerciseAnswer(for: move), !exercise.answer.accepts(attempt) {
            practiceWrong(exercise.feedback(for: attempt))
            return false
        }
        let before = state
        commit(next, startRects: startRects, recordUndo: true, sound: { destination.isFoundation ? $0.foundation() : $0.cardPlace() })
        haptics.medium()
        afterPlayerAction(.move(move), on: before)
        return true
    }

    /// A single tap: send the card wherever it's most useful, or shake it if it can't go anywhere.
    func smartMove(cardID: UUID, from source: PileKind) {
        guard !isLocked else { return }
        if let destination = practiceDestination(for: cardID, from: source) ?? state.bestDestination(for: cardID, from: source),
           tryMove(cardID: cardID, from: source, to: destination) {
            return
        }
        rejectTap(on: cardID)
    }

    // MARK: - Coach & practice

    private func afterPlayerAction(_ action: PlayerAction, on before: GameState) {
        if let exercise {
            practiceSolved = true
            practiceFeedback = .correct(exercise.explanation)
            haptics.won()
            return
        }
        let followedPlan = action == plan.first
        if followedPlan { plan.removeFirst() } else { plan.removeAll() }
        guard AppPreferences.coachEnabled, !followedPlan,
              let verdict = before.coachVerdict(for: action, settings: rules) else { return }
        // The same slip repeated (turning the stock past the same card) only counts once a game.
        if !verdict.isPraise, !loggedWarnings.contains(verdict) {
            loggedWarnings.append(verdict)
            CoachLog.record(verdict.lessonID)
        }
        showTip(.verdict(verdict))
    }

    private func showTip(_ kind: CoachTip.Kind, seconds: Double = 4.5) {
        tipCounter += 1
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { coachTip = CoachTip(id: tipCounter, kind: kind) }
        tipTask?.cancel()
        tipTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation { self?.coachTip = nil }
        }
    }

    func dismissTip() {
        tipTask?.cancel()
        withAnimation { coachTip = nil }
    }

    private func practiceWrong(_ text: LocalizedText) {
        practiceMistakes += 1
        practiceFeedback = .wrong(text)
        haptics.invalid()
    }

    /// The exercise's view of a move: which card went where.
    private func exerciseAnswer(for move: Move) -> ExerciseAnswer? {
        guard let location = state.location(of: move.cardID) else { return nil }
        let code = state.pile(location.pile)[location.index].code
        switch move.destination {
        case .foundation: return .move(card: code, to: .foundation)
        case .tableau(let column): return .move(card: code, to: .column(column))
        case .stock, .waste: return nil
        }
    }

    /// In an exercise, a tap on the answer card sends it to the answer's pile.
    private func practiceDestination(for cardID: UUID, from source: PileKind) -> PileKind? {
        guard let exercise, case .move(let code, let target) = exercise.answer,
              let location = state.location(of: cardID) else { return nil }
        let card = state.pile(location.pile)[location.index]
        guard card.code == code else { return nil }
        switch target {
        case .foundation: return .foundation(card.suit)
        case .column(let column): return .tableau(column)
        case .anyColumn:
            return state.tableau.indices.map { PileKind.tableau($0) }.first { state.canMove(cardID: cardID, from: source, to: $0) }
        }
    }

    /// Sends cards that were dropped in an invalid spot back to their pile from the drop point.
    func flyBack(startRects: [UUID: CGRect]) {
        let backFlights: [CardFlight] = startRects.compactMap { cardID, rect in
            guard let location = state.location(of: cardID) else { return nil }
            let card = state.pile(location.pile)[location.index]
            let slot = PileSlot(pile: location.pile, index: location.index, in: state)
            flightToken += 1
            return CardFlight(token: flightToken, fromCard: card, toCard: card, from: slot, to: slot, fromRect: rect, delay: 0)
        }
        if !UIAccessibility.isReduceMotionEnabled { launch(backFlights) }
        haptics.invalid()
    }

    private func rejectTap(on cardID: UUID) {
        shakeCounts[cardID, default: 0] += 1
        haptics.invalid()
    }

    // MARK: - Hint

    func requestHint() {
        guard !isLocked else { return }
        if let exercise {
            practiceHintUsed = true
            showPracticeAnswer(exercise)
        } else {
            if plan.isEmpty { plan = state.advice(rules) }
            guard let action = plan.first, let reason = point(at: action) else {
                hint = nil
                haptics.invalid()
                return
            }
            showTip(.hint(reason))
        }
        haptics.light()
        fadeHint()
    }

    /// Highlights what `action` plays, and returns why it's worth playing.
    private func point(at action: PlayerAction) -> HintReason? {
        switch action {
        case .draw:
            hint = Hint(stock: true)
            return state.usefulMoves().isEmpty ? .drawStock : .drawForPlan
        case .move(let move):
            guard let location = state.location(of: move.cardID) else { return nil }
            hint = Hint(cardIDs: Set(state.pile(location.pile)[location.index...].map(\.id)), destination: move.destination)
            return state.hintReason(for: move)
        }
    }

    private func fadeHint() {
        hintTask?.cancel()
        hintTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            withAnimation { self?.hint = nil }
        }
    }

    private func showPracticeAnswer(_ exercise: Exercise) {
        switch exercise.answer {
        case .draw:
            hint = Hint(stock: true)
        case .move(let code, _):
            guard let card = (state.tableau.flatMap { $0 } + state.waste).first(where: { $0.code == code }),
                  let location = state.location(of: card.id) else { return }
            let destination = practiceDestination(for: card.id, from: location.pile)
            let ids = state.pile(location.pile)[location.index...].map(\.id)
            hint = Hint(cardIDs: Set(ids), destination: destination)
        }
    }

    private func clearHint() {
        hintTask?.cancel()
        hint = nil
    }

    // MARK: - Auto-complete & stuck detection

    /// Only the banners animate when these flip; the rest of the board isn't caught in the animation.
    private func evaluate() {
        guard exercise == nil else { return }
        let available = !isAutoCompleting && state.autoCompletePlan(rules) != nil
        let stuck = !isAutoCompleting && state.isStuck(rules)
        guard available != autoCompleteAvailable || stuck != isStuck else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            autoCompleteAvailable = available
            isStuck = stuck
        }
    }

    func autoComplete() {
        guard !isLocked, let plan = state.autoCompletePlan(rules) else { return }
        undoStack.append(state)
        self.plan.removeAll()
        isAutoCompleting = true
        autoCompleteAvailable = false
        Task { @MainActor [weak self] in
            await self?.run(plan)
        }
    }

    /// Plays the finishing moves one at a time so the end reads as a cascade.
    private func run(_ plan: [AutoCompleteStep]) async {
        for step in plan {
            // Leaving the board or backgrounding the app stops the cascade; Finish stays available.
            guard isAutoCompleting, !isPaused else { break }
            var next = state
            switch step {
            case .move(let move):
                guard next.apply(move) else { break }
                commit(next, sound: { $0.foundation() })
                haptics.light()
                try? await Task.sleep(nanoseconds: 95_000_000)
            case .draw:
                guard next.draw(rules) else { break }
                commit(next, sound: { $0.cardFlip() })
                try? await Task.sleep(nanoseconds: 140_000_000)
            }
        }
        isAutoCompleting = false
        evaluate()
    }

    // MARK: - Looking back

    func startReview() {
        reviewTask = Task { [weak self] in await self?.reviewGame() }
    }

    /// Takes the board back to the latest position that could still be won, and shows the way on.
    /// It can be undone like any move.
    func reviewGame() async {
        guard exercise == nil, !isLocked, !state.isWon else { return }
        isReviewing = true
        clearHint()
        let history = undoStack + [state]
        let start = history.currentRunStart
        var positions = Array(history[start...])
        // Saved games only keep the last moves, so begin with the deal itself when it's missing.
        if positions[0].moves > 0, let opening = openingPosition() { positions.insert(opening, at: 0) }
        let rules = rules
        let found = await Task.detached(priority: .userInitiated) { [positions] in TurningPoint.find(in: positions, settings: rules) }.value
        isReviewing = false
        // The player may have left the table meanwhile: a saved game must not change behind their back.
        guard !Task.isCancelled else { return }
        guard let found else {
            showTip(.review(.notFound), seconds: 7)
            return
        }
        if found.index == positions.count - 1 {
            showTip(.review(.stillWinnable), seconds: 7)
        } else {
            let movesBack = state.moves - positions[found.index].moves
            var target = positions[found.index]
            target.undosUsed = state.undosUsed + 1
            commit(target, recordUndo: true, sound: { $0.shuffle() })
            showTip(.review(.rewound(moves: movesBack)), seconds: 7)
        }
        plan = found.solution
        if let action = plan.first { _ = point(at: action) }
        fadeHint()
        haptics.light()
    }

    // MARK: - Win

    private func checkWin() {
        guard exercise == nil, state.isWon, !winRecorded else { return }
        winRecorded = true
        stopTimer()
        isAutoCompleting = false
        var records = (isBestTime: false, isBestScore: false)
        if !state.isReplay {
            records = statsStore.recordWin(time: clock.seconds, score: state.score, moves: state.moves)
            GameCenter.shared.reportWin(
                score: state.score,
                seconds: clock.seconds,
                drawThree: rules.drawMode == .drawThree && !state.drewOne,
                usedUndo: state.undosUsed > 0,
                stats: statsStore.load()
            )
        }
        if case .daily(let day) = slot { DailyChallenge.record(clock.seconds, for: day) }
        haptics.won()
        sounds.win()
        GameStateStore.clearState(slot)
        let result = WinResult(
            score: state.score,
            seconds: clock.seconds,
            moves: state.moves,
            isBestTime: records.isBestTime,
            isBestScore: records.isBestScore
        )
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            // A new game may already have been dealt.
            guard let self, self.state.isWon else { return }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { self.winResult = result }
        }
    }

    private func recordAbandonIfInProgress() {
        guard state.isInProgress, !state.isReplay, !isDaily else { return }
        statsStore.recordAbandon()
    }
}
