import XCTest
@testable import iVidiSolitaire

/// The hint, the coach, "no moves left" and the solver, checked against each other over many games.
final class AdvisorTests: XCTestCase {
    private let modes: [(String, GameSettings)] = [
        ("draw one", GameSettings()),
        ("draw three", GameSettings(drawMode: .drawThree)),
        ("draw three, limited", GameSettings(drawMode: .drawThree, recycleMode: .limited, recycleLimit: 2)),
    ]

    private func play(_ action: PlayerAction, on state: inout GameState, _ settings: GameSettings) -> Bool {
        switch action {
        case .draw: return state.draw(settings)
        case .move(let move): return state.apply(move)
        }
    }

    private func card(_ code: String, up: Bool = true) -> Card {
        var card = Card(code: code)!
        card.isFaceUp = up
        return card
    }

    func testFollowingTheHintIsNeverCriticisedAndAlwaysEnds() {
        for (name, settings) in modes {
            for seed in UInt64(0)..<40 {
                var state = Deals.deal(seed: seed)
                var rounds = 0
                while !state.isWon, state.autoCompletePlan(settings) == nil {
                    let advice = state.advice(settings)
                    guard let first = advice.first else { break }
                    let verdict = state.coachVerdict(for: first, settings: settings)
                    XCTAssertTrue(verdict?.isPraise ?? true, "\(name), seed \(seed): the coach objects to the hint with \(String(describing: verdict))")
                    XCTAssertFalse(state.isStuck(settings), "\(name), seed \(seed): there's a hint, so the game isn't stuck")
                    for action in advice { XCTAssertTrue(play(action, on: &state, settings), "\(name), seed \(seed): illegal hint") }
                    rounds += 1
                    guard rounds < 300 else { XCTFail("\(name), seed \(seed): the hints go round in circles"); break }
                }
                if state.isStuck(settings) {
                    XCTAssertNil(KlondikeSolver(nodeLimit: 500).solve(state, settings: settings), "\(name), seed \(seed): called lost but can be won")
                }
            }
        }
    }

    func testDrawThreeIsStuckWhenTheOnlyPlayableCardNeverSurfaces() {
        var state = GameState()
        for suit in Suit.allCases { state.foundations[suit] = [] }
        state.tableau[0] = [card("5C", up: false), card("9H")]
        state.tableau[1] = [card("6C", up: false), card("9S")]
        // Drawn three at a time only 4D comes to the top; 8S stays buried under it.
        state.stock = [card("4D", up: false), card("8S", up: false), card("4H", up: false)]
        XCTAssertTrue(state.isStuck(GameSettings(drawMode: .drawThree)))
        XCTAssertFalse(state.isStuck(GameSettings()))
    }

    func testTakingACardBackFromTheFoundationKeepsTheGameAlive() {
        var state = GameState()
        for suit in Suit.allCases { state.foundations[suit] = [] }
        state.foundations[.hearts] = ["AH", "2H", "3H", "4H", "5H"].map { card($0) }
        state.tableau[0] = [card("2C", up: false), card("6S")]
        state.tableau[1] = [card("3C", up: false), card("4S")]
        // Nothing moves directly, but 5♥ back onto 6♠ makes room for 4♠, which reveals a card.
        let advice = state.advice(GameSettings())
        XCTAssertEqual(advice.count, 2)
        XCTAssertFalse(state.isStuck(GameSettings()))
        for action in advice { XCTAssertTrue(play(action, on: &state, GameSettings())) }
        XCTAssertTrue(state.tableau[1][0].isFaceUp)
    }

    func testTheHintOpensTheTallestColumnFirst() {
        var state = GameState()
        for suit in Suit.allCases { state.foundations[suit] = [] }
        state.tableau[0] = [card("TS")]
        state.tableau[1] = [card("2C", up: false), card("9H")]
        state.tableau[2] = [card("3C", up: false), card("4C", up: false), card("5C", up: false), card("9D")]
        XCTAssertEqual(state.recommendedMove()?.source, .tableau(2))
    }

    // MARK: - Solver and deals

    func testSolutionsWinWhenPlayedByTheRules() throws {
        for (name, settings) in modes {
            for seed in UInt64(0)..<8 {
                var state = Deals.winnable(from: seed &* 1_000, settings: settings)
                let solution = try XCTUnwrap(KlondikeSolver().solve(state, settings: settings), name)
                for action in solution { XCTAssertTrue(play(action, on: &state, settings), name) }
                XCTAssertTrue(state.isWon, name)
            }
        }
    }

    func testTheSolverStartsFromTheMiddleOfAGame() throws {
        let settings = GameSettings(drawMode: .drawThree)
        var state = Deals.winnable(from: 5, settings: settings)
        let opening = try XCTUnwrap(KlondikeSolver().solve(state, settings: settings))
        for action in opening.prefix(opening.count / 2) { XCTAssertTrue(play(action, on: &state, settings)) }
        for action in try XCTUnwrap(KlondikeSolver().solve(state, settings: settings)) { XCTAssertTrue(play(action, on: &state, settings)) }
        XCTAssertTrue(state.isWon)
    }

    func testADealDependsOnlyOnItsSeed() {
        func codes(_ state: GameState) -> [String] { GameState.allPiles.flatMap { state.pile($0) }.map(\.code) }
        XCTAssertEqual(codes(Deals.deal(seed: 42)), codes(Deals.deal(seed: 42)))
        XCTAssertNotEqual(codes(Deals.deal(seed: 42)), codes(Deals.deal(seed: 43)))
        XCTAssertEqual(Set(codes(Deals.deal(seed: 42))).count, 52)
    }

    /// Changing the shuffle, the solver or the seeds would give players on different versions a
    /// different deal on the same day. If this fails, that's what just happened.
    func testTheDailyDealsNeverChange() {
        let expected: [String: UInt64] = [
            "2026-01-01": 17486582413981831226,
            "2026-12-16": 8166465692045708220,
            "2026-12-17": 9792689543486276748,
            "2027-02-28": 14351278713084514986,
            "2028-02-29": 3792080678136949382,
        ]
        for (day, seed) in expected { XCTAssertEqual(DailyChallenge.deal(for: day).seed, seed, day) }
    }

    func testStreakCountsBackFromTodayOrYesterday() {
        let today = DailyChallenge.date(of: "2026-03-01")!
        XCTAssertEqual(DailyChallenge.streak(in: [:], today: today), 0)
        XCTAssertEqual(DailyChallenge.streak(in: ["2026-02-28": 1, "2026-02-27": 1], today: today), 2, "today can still be played")
        XCTAssertEqual(DailyChallenge.streak(in: ["2026-03-01": 1, "2026-02-28": 1, "2026-02-26": 1], today: today), 2)
        XCTAssertEqual(DailyChallenge.streak(in: ["2026-02-27": 1], today: today), 0)
    }

    func testDrawingOneCardIsRemembered() {
        var state = Deals.deal(seed: 1)
        state.draw(GameSettings(drawMode: .drawThree))
        XCTAssertFalse(state.drewOne)
        state.draw(GameSettings())
        XCTAssertTrue(state.drewOne, "switching to draw three at the end must not unlock its achievement")
    }

    // MARK: - Texts and languages

    func testTheBundleDeclaresBothLanguages() {
        XCTAssertEqual(Set(Bundle.main.localizations).intersection(["en", "pt-PT"]), ["en", "pt-PT"])
    }
}
