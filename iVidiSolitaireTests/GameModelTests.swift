import XCTest
@testable import iVidiSolitaire

@MainActor
final class GameModelTests: XCTestCase {
    private var suiteName = ""

    override func setUp() async throws {
        suiteName = "iVidiSolitaireTests.\(UUID().uuidString)"
        GameStateStore.defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() async throws {
        GameStateStore.defaults.removePersistentDomain(forName: suiteName)
        GameStateStore.defaults = .standard
    }

    private func card(_ rank: Rank, _ suit: Suit, up: Bool = true) -> Card {
        Card(suit: suit, rank: rank, isFaceUp: up)
    }

    /// A board one step from the end: every card on its foundation except the four kings,
    /// which sit face up on the tableau.
    private func almostWonState() -> GameState {
        var state = GameState()
        for suit in Suit.allCases {
            state.foundations[suit] = Rank.allCases.filter { $0 != .king }.map { card($0, suit) }
        }
        for (i, suit) in Suit.allCases.enumerated() { state.tableau[i] = [card(.king, suit)] }
        state.moves = 40
        return state
    }

    func testUndoRestoresTheBoardButNotTheClock() {
        let game = GameModel(startFresh: true)
        game.clock.seconds = 42
        let before = game.state
        game.drawFromStock()
        XCTAssertNotEqual(game.state.stock.count, before.stock.count)

        game.clock.seconds = 50
        game.undo()
        XCTAssertEqual(game.state.stock.map(\.id), before.stock.map(\.id))
        XCTAssertEqual(game.clock.seconds, 50, "undo must not wind the clock back")
        XCTAssertEqual(game.state.elapsedSeconds, 50)
    }

    func testStartingANewGameMidwayCountsAsAbandoned() {
        let game = GameModel(startFresh: true)
        game.drawFromStock()
        game.newGame()
        let stats = StatsStore().load()
        XCTAssertEqual(stats.gamesPlayed, 1)
        XCTAssertEqual(stats.gamesWon, 0)
        XCTAssertEqual(game.state.moves, 0)
        XCTAssertFalse(game.canUndo)
    }

    func testFreshDealIsNotCountedWhenReplaced() {
        let game = GameModel(startFresh: true)
        game.newGame()
        XCTAssertEqual(StatsStore().load().gamesPlayed, 0)
    }

    func testTapOnACardThatCannotMoveShakesItAndChangesNothing() {
        var state = GameState()
        let stuck = card(.five, .clubs)
        state.tableau[0] = [card(.two, .hearts, up: false), stuck]
        state.tableau[1] = [card(.nine, .hearts)]
        state.stock = [card(.ace, .spades, up: false)]
        GameStateStore.saveState(state)

        let game = GameModel()
        game.smartMove(cardID: stuck.id, from: .tableau(0))
        XCTAssertEqual(game.state, state)
        XCTAssertEqual(game.shakeCounts[stuck.id], 1)
        XCTAssertFalse(game.canUndo)
    }

    func testUndoHistorySurvivesClosingTheApp() {
        let first = GameModel(startFresh: true)
        let dealt = first.state
        first.drawFromStock()
        first.drawFromStock()
        first.pause()

        let reopened = GameModel()
        XCTAssertEqual(reopened.state.waste.count, 2)
        XCTAssertTrue(reopened.canUndo)
        reopened.undo()
        reopened.undo()
        XCTAssertEqual(reopened.state.stock.map(\.id), dealt.stock.map(\.id))
        XCTAssertFalse(reopened.canUndo)
    }

    func testStaleUndoHistoryIsIgnored() {
        let first = GameModel(startFresh: true)
        first.drawFromStock()
        first.pause()
        // A later move is saved without its history (as if the app was killed mid-game).
        first.drawFromStock()

        let reopened = GameModel()
        XCTAssertFalse(reopened.canUndo, "history saved for an older board must not be used")
    }

    func testAutoCompleteWinsAndRecordsTheWin() async throws {
        GameStateStore.saveState(almostWonState())
        let game = GameModel()
        XCTAssertTrue(game.autoCompleteAvailable)
        game.autoComplete()
        try await Task.sleep(nanoseconds: 1_500_000_000)

        XCTAssertTrue(game.state.isWon)
        XCTAssertEqual(game.winResult?.moves, 44)
        XCTAssertEqual(StatsStore().load().gamesWon, 1)
        XCTAssertNil(GameStateStore.loadState(), "a won game is not offered for resuming")
    }

    func testSavedGameFromAnOlderVersionStillLoads() throws {
        // No elapsedSeconds / recyclesUsed keys.
        var state = GameState()
        state.tableau[0] = [card(.king, .hearts)]
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as! [String: Any]
        json.removeValue(forKey: "elapsedSeconds")
        json.removeValue(forKey: "recyclesUsed")
        let decoded = try JSONDecoder().decode(GameState.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.tableau[0].first?.rank, .king)
        XCTAssertEqual(decoded.recyclesUsed, 0)

        let settings = try JSONDecoder().decode(GameSettings.self, from: Data(#"{"drawMode":"drawThree"}"#.utf8))
        XCTAssertEqual(settings.drawMode, .drawThree)
        XCTAssertEqual(settings.recycleLimit, 3)
    }

    // MARK: - Restart, replay and review

    private func codes(_ state: GameState) -> [[String]] { GameState.allPiles.map { state.pile($0).map(\.code) } }

    func testRestartPutsTheSameDealBackAndCanBeUndone() {
        let game = GameModel(startFresh: true)
        let dealt = game.state
        game.clock.seconds = 30
        for _ in 0..<3 { game.drawFromStock() }
        let played = game.state
        game.restart()
        XCTAssertEqual(codes(game.state), codes(dealt))
        XCTAssertEqual(Set(game.state.stock.map(\.id)), Set(dealt.stock.map(\.id)), "the same cards, so they animate home")
        XCTAssertEqual(game.state.moves, 0)
        XCTAssertEqual(game.state.undosUsed, 1)
        XCTAssertEqual(game.clock.seconds, 30, "restarting doesn't buy a better time")
        game.undo()
        XCTAssertEqual(codes(game.state), codes(played))
        XCTAssertEqual(StatsStore().load().gamesPlayed, 0)
    }

    func testReplayingAWonDealDoesNotCount() async throws {
        var won = almostWonState()
        won.seed = 7
        GameStateStore.saveState(won)
        let game = GameModel()
        game.autoComplete()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertTrue(game.state.isWon)
        game.replay()
        XCTAssertEqual(codes(game.state), codes(Deals.deal(seed: 7)))
        XCTAssertTrue(game.state.isReplay)
        XCTAssertNil(game.winResult)
        game.drawFromStock()
        game.newGame()
        XCTAssertEqual(StatsStore().load().gamesPlayed, 1, "only the first win counts; leaving the replay isn't a loss")
        XCTAssertFalse(game.state.isReplay)
    }

    func testReviewGoesBackToAWinnablePositionAndLeadsToAWin() async throws {
        let game = GameModel(startFresh: true)
        // Play badly: always the last legal tap available, never the advice.
        for step in 0..<80 {
            let column = step % 7
            if step % 3 == 0, let card = game.state.tableau[column].last { game.smartMove(cardID: card.id, from: .tableau(column)) }
            else { game.drawFromStock() }
        }
        await game.reviewGame()
        let review = try XCTUnwrap(game.coachTip)
        guard case .review(let result) = review.kind else { return XCTFail("expected a review") }
        XCTAssertNotEqual(result, .notFound, "the game was dealt winnable, so there is always a way back")

        // Following the hints from there wins.
        for _ in 0..<400 where !game.state.isWon && !game.autoCompleteAvailable {
            game.requestHint()
            let hint = try XCTUnwrap(game.hint)
            if hint.stock { game.drawFromStock(); continue }
            let destination = try XCTUnwrap(hint.destination)
            // The hinted run starts at the card that can move to the destination.
            let moved = hint.cardIDs.contains { id in
                game.state.location(of: id).map { game.tryMove(cardID: id, from: $0.pile, to: destination) } ?? false
            }
            XCTAssertTrue(moved)
        }
        XCTAssertTrue(game.state.isWon || game.autoCompleteAvailable)
        if case .verdict(let verdict) = game.coachTip?.kind { XCTAssertTrue(verdict.isPraise) }
    }

    // MARK: - Daily challenge

    func testTheDailyChallengeLeavesTheMainGameAlone() {
        let main = GameModel(startFresh: true)
        main.drawFromStock()
        main.pause()
        let daily = GameModel(slot: .daily(day: "2026-12-16"))
        daily.drawFromStock()
        daily.pause()

        XCTAssertEqual(codes(GameModel().state), codes(main.state))
        XCTAssertEqual(codes(GameModel(slot: .daily(day: "2026-12-16")).state), codes(daily.state))
        XCTAssertEqual(GameModel(slot: .daily(day: "2026-12-15")).state.moves, 0, "another day is another deal")
        XCTAssertEqual(StatsStore().load().gamesPlayed, 0)
    }

    func testTheDailyChallengeIgnoresThePlayersDrawMode() {
        let daily = GameModel(settings: GameSettings(drawMode: .drawThree), slot: .daily(day: "2026-12-16"))
        daily.drawFromStock()
        XCTAssertEqual(daily.state.waste.count, 1)
    }

    func testWinningTheDailyChallengeMarksTheDay() async throws {
        GameStateStore.saveState(almostWonState(), .daily(day: "2026-12-16"))
        let game = GameModel(slot: .daily(day: "2026-12-16"))
        game.clock.seconds = 99
        game.autoComplete()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(DailyChallenge.results()["2026-12-16"], 99)
        XCTAssertEqual(StatsStore().load().gamesWon, 1)
        XCTAssertTrue(GameModel(slot: .daily(day: "2026-12-16")).state.isReplay, "playing it again is just for fun")
    }

    // MARK: - After a win, and leaving half way

    func testAWonGameCannotBeUndoneOrRestarted() async throws {
        var almost = almostWonState()
        almost.seed = 7
        GameStateStore.saveState(almost)
        let game = GameModel()
        game.autoComplete()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertFalse(game.canUndo)
        XCTAssertFalse(game.canRestart)
        game.undo()
        game.restart()
        XCTAssertTrue(game.state.isWon)
    }

    func testTheWinScreenNeverCoversANewGame() async throws {
        var state = almostWonState()
        for (i, suit) in Suit.allCases.enumerated() where i > 0 {
            state.foundations[suit]?.append(state.tableau[i].removeLast())
        }
        GameStateStore.saveState(state)
        let game = GameModel()
        let king = try XCTUnwrap(game.state.tableau[0].last)
        game.smartMove(cardID: king.id, from: .tableau(0))
        XCTAssertTrue(game.state.isWon)
        game.newGame()
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertNil(game.winResult)
    }

    func testRestartingAndThenGivingUpIsStillALoss() {
        let game = GameModel(startFresh: true)
        game.drawFromStock()
        game.restart()
        XCTAssertTrue(game.state.isInProgress)
        game.newGame()
        XCTAssertEqual(StatsStore().load().gamesPlayed, 1)
    }

    func testReviewAfterARestartKeepsAGoodAttempt() async throws {
        let game = GameModel(startFresh: true)
        for _ in 0..<30 { game.drawFromStock() }
        game.restart()
        let solution = try XCTUnwrap(KlondikeSolver().solve(game.state, settings: game.rules))
        for action in solution.prefix(12) {
            if case .move(let move) = action { game.tryMove(cardID: move.cardID, from: move.source, to: move.destination) } else { game.drawFromStock() }
        }
        let before = game.state
        await game.reviewGame()
        XCTAssertEqual(codes(game.state), codes(before), "the game can still be won, so nothing is taken back")
        XCTAssertEqual(game.coachTip?.kind, .review(.stillWinnable))
    }

    func testLeavingDuringAReviewChangesNothing() async throws {
        let game = GameModel(startFresh: true)
        for _ in 0..<10 { game.drawFromStock() }
        game.dismissTip()
        let before = game.state
        game.startReview()
        await Task.yield()
        game.pause()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertFalse(game.isReviewing)
        XCTAssertNil(game.coachTip)
        XCTAssertEqual(codes(game.state), codes(before))
    }

    func testThePreparedDealFollowsTheRules() async throws {
        let strict = GameSettings(drawMode: .drawThree)
        for settings in [GameSettings(), strict, strict, GameSettings()] {
            let deal = DealQueue.next(settings)
            XCTAssertNotNil(KlondikeSolver().solve(deal, settings: settings))
            try await Task.sleep(nanoseconds: 400_000_000)
        }
    }
}
