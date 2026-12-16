import Foundation

/// The one opinion about what to play next. The hint shows it, the coach never argues with it,
/// and "no moves left" means it has nothing to offer.
extension GameState {
    /// Every useful move the coach has nothing against, best first; if the coach objects to all of
    /// them, the best one that still makes real progress.
    func recommendedMove() -> Move? {
        let moves = rankedMoves()
        if let sound = moves.first(where: { objection(to: .move($0)) == nil && leadsSomewhere($0) }) { return sound }
        return moves.first { reveals($0) || $0.destination.isFoundation }
    }

    /// Splitting a run is only worth it if the card it uncovers should then go up: otherwise the next
    /// hint would put the run straight back.
    private func leadsSomewhere(_ move: Move) -> Bool {
        guard case .tableau(let column) = move.source, !move.destination.isFoundation, !reveals(move),
              let index = tableau[column].firstIndex(where: { $0.id == move.cardID }), index > 0 else { return true }
        let uncovered = tableau[column][index - 1]
        var next = self
        next.apply(move)
        return next.objection(to: .move(Move(cardID: uncovered.id, source: .tableau(column), destination: .foundation(uncovered.suit)))) == nil
    }

    /// What to do from here, one action at a time. Usually a single move or a few draws; now and then
    /// a short sequence that rearranges the board so a new card can be played. Empty when there's nothing to offer.
    func advice(_ settings: GameSettings) -> [PlayerAction] {
        if isWon { return [] }
        if let move = recommendedMove() { return [.move(move)] }
        switch lookAhead(settings) {
        case .found(let plan): return plan
        case .deadEnd: return []
        case .unknown: return KlondikeSolver().solve(self, settings: settings) ?? []
        }
    }

    /// True when no sequence of moves and draws can turn over a hidden card, use a card from the
    /// waste or send one more to the foundations.
    func isStuck(_ settings: GameSettings) -> Bool {
        guard !isWon, recommendedMove() == nil, case .deadEnd = lookAhead(settings) else { return false }
        return true
    }

    /// `usefulMoves()` with the moves that open a column ordered by how many hidden cards it has.
    private func rankedMoves() -> [Move] {
        let moves = usefulMoves()
        func hidden(_ move: Move) -> Int {
            guard reveals(move), case .tableau(let column) = move.source else { return 0 }
            return hiddenCount(column)
        }
        let foundation = moves.filter(\.destination.isFoundation)
        let revealing = moves.filter { !$0.destination.isFoundation && reveals($0) }
        let rest = moves.filter { !$0.destination.isFoundation && !reveals($0) }
        // Enumerated so equal columns keep their order (`sorted` alone doesn't promise it).
        let byHeight = revealing.enumerated().sorted { (hidden($0.element), $1.offset) > (hidden($1.element), $0.offset) }.map(\.element)
        return foundation + byHeight + rest
    }

    // MARK: - Looking ahead

    /// How many draws bring each card of the stock and waste to the top, in the order they come up.
    /// Drawing three at a time, the cards in between never surface and aren't listed.
    func upcomingCards(_ settings: GameSettings) -> [(card: Card, draws: Int)] {
        var result: [(card: Card, draws: Int)] = []
        var seen = Set<UUID>()
        var state = self
        var draws = 0, turns = 0
        while true {
            if let top = state.waste.last, seen.insert(top.id).inserted { result.append((top, draws)) }
            if state.stock.isEmpty { turns += 1 }
            // Two turns see the rest of this pass and one whole pass; after that it repeats.
            guard turns < 2, state.draw(settings) else { return result }
            draws += 1
        }
    }

    private enum LookAhead {
        case found([PlayerAction])
        case deadEnd
        /// Too many positions to check them all, so it can't be called lost.
        case unknown
    }

    /// The shortest way to reveal a hidden card or play one from the waste, if rearranging the
    /// face-up cards (including taking some back from the foundations) makes it possible.
    private func lookAhead(_ settings: GameSettings, limit: Int = 600) -> LookAhead {
        let upcoming = upcomingCards(settings)

        func progress(from state: GameState) -> [PlayerAction]? {
            for column in state.tableau.indices {
                guard let index = state.tableau[column].firstIndex(where: \.isFaceUp), index > 0 else { continue }
                let card = state.tableau[column][index]
                if let move = state.moves(of: card.id, from: .tableau(column)).first { return [.move(move)] }
            }
            for (card, draws) in upcoming {
                let move: Move? = if state.canPlaceOnFoundation(card) {
                    Move(cardID: card.id, source: .waste, destination: .foundation(card.suit))
                } else {
                    state.tableau.indices.first { Self.canStack(card, on: state.tableau[$0].last) }
                        .map { Move(cardID: card.id, source: .waste, destination: .tableau($0)) }
                }
                if let move { return Array(repeating: .draw, count: draws) + [.move(move)] }
            }
            return nil
        }

        var queue: [(state: GameState, path: [PlayerAction])] = [(self, [])]
        var seen: Set<[[UUID]]> = [tableau.map { $0.map(\.id) }]
        var head = 0
        while head < queue.count {
            let (state, path) = queue[head]
            head += 1
            if let last = progress(from: state) { return .found(path + last) }
            for move in state.rearrangements() {
                var next = state
                next.apply(move)
                guard seen.insert(next.tableau.map { $0.map(\.id) }).inserted else { continue }
                guard seen.count < limit else { return .unknown }
                queue.append((next, path + [.move(move)]))
            }
        }
        return .deadEnd
    }

    private func moves(of cardID: UUID, from source: PileKind) -> [Move] {
        let piles = Suit.allCases.map { PileKind.foundation($0) } + tableau.indices.map { PileKind.tableau($0) }
        return piles.filter { canMove(cardID: cardID, from: source, to: $0) }
            .map { Move(cardID: cardID, source: source, destination: $0) }
    }

    /// The moves between columns and foundations that can open up something new. Shifting part of a run
    /// to another card of the same rank and colour only matters if the card underneath can go up.
    private func rearrangements() -> [Move] {
        var result: [Move] = []
        for column in tableau.indices {
            let pile = tableau[column]
            for index in pile.indices where pile[index].isFaceUp {
                let uncovers = index > 0 && pile[index - 1].isFaceUp && canPlaceOnFoundation(pile[index - 1])
                guard index == 0 || index == pile.count - 1 || uncovers else { continue }
                result += moves(of: pile[index].id, from: .tableau(column)).filter { move in
                    if move.destination.isFoundation { return true }
                    guard case .tableau(let other) = move.destination else { return false }
                    return uncovers || (index == 0 && !tableau[other].isEmpty)
                }
            }
        }
        for suit in Suit.allCases {
            if let top = foundations[suit]?.last, top.rank != .ace { result += moves(of: top.id, from: .foundation(suit)) }
        }
        return result
    }
}
