import Foundation

/// Looks for a way to win from a position, knowing every card (including the face-down ones).
///
/// It is a depth-first search with a limit on the positions it visits, so `nil` means "no win found",
/// never "this can't be won". A returned solution is always a real, playable sequence.
struct KlondikeSolver {
    /// Positions to visit before giving up.
    var nodeLimit = 4_000

    /// The moves and draws that win from `state`, or nil if none was found within the limit.
    func solve(_ state: GameState, settings: GameSettings) -> [PlayerAction]? {
        guard !state.isWon else { return [] }
        var search = Search(state: state, settings: settings, nodeLimit: nodeLimit)
        return search.run().map { $0.flatMap { $0.actions(ids: search.ids) } }
    }

    // MARK: - Compact board

    /// Cards are numbers 0...51 (suit * 13 + rank), which keeps copying and hashing a position cheap.
    private struct Board: Hashable {
        var columns: [[UInt8]]
        var hidden: [UInt8]
        /// How many cards each suit has on its foundation.
        var foundations: [UInt8]
        /// The waste (bottom to top) followed by the stock (next card to draw first). Drawing and
        /// turning the pile over never reorder it, so `wasteCount` says everything about the position.
        var talon: [UInt8]
        var wasteCount: Int
        var recycles: Int

        var isWon: Bool { foundations.allSatisfy { $0 == 13 } }

        static func rank(_ card: UInt8) -> UInt8 { card % 13 }
        static func suit(_ card: UInt8) -> Int { Int(card / 13) }
        static func isRed(_ card: UInt8) -> Bool { card < 26 }

        func fitsFoundation(_ card: UInt8) -> Bool { foundations[Self.suit(card)] == Self.rank(card) }

        func fits(_ card: UInt8, onColumn column: Int) -> Bool {
            guard let top = columns[column].last else { return Self.rank(card) == 12 }
            return Self.rank(top) == Self.rank(card) + 1 && Self.isRed(top) != Self.isRed(card)
        }

        /// A card nothing on the tableau can still need: both opposite-colour cards one rank lower are up already.
        func isSafeOnFoundation(_ card: UInt8) -> Bool {
            let rank = Self.rank(card)
            guard rank > 1 else { return true }
            let opposite = Self.isRed(card) ? foundations[2...3] : foundations[0...1]
            return opposite.allSatisfy { $0 >= rank }
        }

        mutating func flipTop(of column: Int) {
            if !columns[column].isEmpty, Int(hidden[column]) == columns[column].count { hidden[column] -= 1 }
        }
    }

    private enum Target { case foundation, column(Int) }

    private enum Step {
        /// Moves the cards of `column` from `index` up.
        case tableau(column: Int, index: Int, to: Target)
        /// Draws `draws` times (turning the pile over counts as one), then plays the top of the waste.
        case talon(draws: Int, position: Int, recycles: Int, to: Target)
        case fromFoundation(suit: Int, toColumn: Int)
    }

    /// One step with the cards it touches, ready to be turned into moves on the real board.
    private struct PlayedStep {
        let step: Step
        let card: UInt8

        func actions(ids: [UUID]) -> [PlayerAction] {
            let id = ids[Int(card)]
            let suit = Suit.allCases[Board.suit(card)]
            func pile(_ target: Target) -> PileKind {
                switch target {
                case .foundation: return .foundation(suit)
                case .column(let column): return .tableau(column)
                }
            }
            switch step {
            case .tableau(let column, _, let target):
                return [.move(Move(cardID: id, source: .tableau(column), destination: pile(target)))]
            case .talon(let draws, _, _, let target):
                return Array(repeating: .draw, count: draws) + [.move(Move(cardID: id, source: .waste, destination: pile(target)))]
            case .fromFoundation(_, let column):
                return [.move(Move(cardID: id, source: .foundation(suit), destination: .tableau(column)))]
            }
        }
    }

    // MARK: - Search

    private struct Search {
        let ids: [UUID]
        private let start: Board
        private let drawCount: Int
        private let recycleLimit: Int?
        private let nodeLimit: Int
        private var visited: Set<Board> = []

        init(state: GameState, settings: GameSettings, nodeLimit: Int) {
            var ids = [UUID](repeating: UUID(), count: 52)
            func code(_ card: Card) -> UInt8 {
                let value = Suit.allCases.firstIndex(of: card.suit)! * 13 + card.rank.rawValue - 1
                ids[value] = card.id
                return UInt8(value)
            }
            start = Board(
                columns: state.tableau.map { $0.map(code) },
                hidden: state.tableau.map { column in UInt8(column.filter { !$0.isFaceUp }.count) },
                foundations: Suit.allCases.map { suit in UInt8((state.foundations[suit] ?? []).map(code).count) },
                talon: (state.waste + state.stock.reversed()).map(code),
                wasteCount: state.waste.count,
                recycles: settings.recycleMode == .limited ? state.recyclesUsed : 0
            )
            self.ids = ids
            drawCount = settings.drawMode == .drawOne ? 1 : 3
            recycleLimit = settings.recycleMode == .limited ? settings.recycleLimit : nil
            self.nodeLimit = nodeLimit
        }

        /// Iterative depth-first search: each frame keeps the moves it hasn't tried yet.
        mutating func run() -> [PlayedStep]? {
            struct Frame {
                let board: Board
                let steps: [Step]
                var next = 0
            }
            visited.insert(key(start))
            var stack = [Frame(board: start, steps: steps(from: start))]
            var path: [PlayedStep] = []
            while let top = stack.last {
                guard top.next < top.steps.count else {
                    stack.removeLast()
                    _ = path.popLast()
                    continue
                }
                stack[stack.count - 1].next += 1
                let (board, played) = apply(top.steps[top.next], to: top.board)
                guard visited.insert(key(board)).inserted else { continue }
                path.append(played)
                if board.isWon { return path }
                guard visited.count < nodeLimit else { return nil }
                stack.append(Frame(board: board, steps: steps(from: board)))
            }
            return nil
        }

        /// Positions that only differ in column order play the same. Turning one card at a time with
        /// no limit on passes, where the waste stands makes no difference either.
        private func key(_ board: Board) -> Board {
            var key = board
            let order = (0..<7).sorted {
                (board.columns[$0].first ?? 255, $0) < (board.columns[$1].first ?? 255, $1)
            }
            key.columns = order.map { board.columns[$0] }
            key.hidden = order.map { board.hidden[$0] }
            if drawCount == 1 && recycleLimit == nil { key.wasteCount = 0 }
            return key
        }

        private func apply(_ step: Step, to board: Board) -> (Board, PlayedStep) {
            var next = board
            let moved: [UInt8]
            let target: Target
            switch step {
            case .tableau(let column, let index, let destination):
                moved = Array(next.columns[column][index...])
                next.columns[column].removeSubrange(index...)
                next.flipTop(of: column)
                target = destination
            case .talon(_, let position, let recycles, let destination):
                moved = [next.talon.remove(at: position)]
                next.wasteCount = position
                next.recycles = recycles
                target = destination
            case .fromFoundation(let suit, let column):
                next.foundations[suit] -= 1
                moved = [UInt8(suit * 13) + next.foundations[suit]]
                target = .column(column)
            }
            switch target {
            case .foundation: next.foundations[Board.suit(moved[0])] += 1
            case .column(let column): next.columns[column] += moved
            }
            return (next, PlayedStep(step: step, card: moved[0]))
        }

        /// Every card that can come to the top of the waste, with the draws needed to get there.
        private func reachableTalon(_ board: Board) -> [(position: Int, draws: Int, recycles: Int)] {
            let count = board.talon.count
            var result: [(position: Int, draws: Int, recycles: Int)] = []
            var seen = Set<Int>()
            var waste = board.wasteCount, draws = 0, recycles = board.recycles, turns = 0
            while true {
                if waste > 0, seen.insert(waste).inserted { result.append((waste - 1, draws, recycles)) }
                if waste < count {
                    waste = min(waste + drawCount, count)
                } else {
                    guard count > 0, turns == 0, recycleLimit.map({ board.recycles < $0 }) ?? true else { break }
                    waste = 0
                    turns = 1
                    if recycleLimit != nil { recycles += 1 }
                }
                draws += 1
            }
            return result
        }

        /// The moves worth trying from a position, most promising first.
        private func steps(from board: Board) -> [Step] {
            for column in 0..<7 {
                if let top = board.columns[column].last, board.fitsFoundation(top), board.isSafeOnFoundation(top) {
                    return [.tableau(column: column, index: board.columns[column].count - 1, to: .foundation)]
                }
            }

            var foundation: [Step] = [], revealing: [(Step, UInt8)] = [], uncovering: [Step] = [], freeing: [Step] = [], lowering: [Step] = []
            let emptyColumn = (0..<7).first { board.columns[$0].isEmpty }

            for column in 0..<7 where !board.columns[column].isEmpty {
                let cards = board.columns[column]
                let base = Int(board.hidden[column])
                if board.fitsFoundation(cards[cards.count - 1]) {
                    let step = Step.tableau(column: column, index: cards.count - 1, to: .foundation)
                    if base == cards.count - 1 && base > 0 { revealing.append((step, board.hidden[column])) } else { foundation.append(step) }
                }
                for index in base..<cards.count {
                    let uncovers = index > base && board.fitsFoundation(cards[index - 1])
                    guard index == base || uncovers else { continue }
                    for other in 0..<7 where other != column && board.fits(cards[index], onColumn: other) {
                        if board.columns[other].isEmpty && (other != emptyColumn || index == 0) { continue }
                        let step = Step.tableau(column: column, index: index, to: .column(other))
                        if uncovers {
                            uncovering.append(step)
                        } else if index > 0 {
                            revealing.append((step, board.hidden[column]))
                        } else {
                            freeing.append(step)
                        }
                    }
                }
            }

            var fromTalon: [Step] = []
            for reach in reachableTalon(board) {
                let card = board.talon[reach.position]
                if board.fitsFoundation(card) {
                    fromTalon.append(.talon(draws: reach.draws, position: reach.position, recycles: reach.recycles, to: .foundation))
                }
                for column in 0..<7 where board.fits(card, onColumn: column) {
                    if board.columns[column].isEmpty && column != emptyColumn { continue }
                    fromTalon.append(.talon(draws: reach.draws, position: reach.position, recycles: reach.recycles, to: .column(column)))
                }
            }

            for suit in 0..<4 where board.foundations[suit] > 2 {
                let card = UInt8(suit * 13) + board.foundations[suit] - 1
                for column in 0..<7 where !board.columns[column].isEmpty && board.fits(card, onColumn: column) {
                    lowering.append(.fromFoundation(suit: suit, toColumn: column))
                }
            }

            revealing.sort { $0.1 > $1.1 }
            return revealing.map(\.0) + foundation + uncovering + fromTalon + freeing + lowering
        }
    }
}
