# 🃏 iVidiSolitaire

> Klondike Solitaire that teaches you to win: an Academy of strategy lessons, a coach at the table, and Game Center.

[Report Bug](https://github.com/VidiPT89/iVidiSolitaire/issues) · [Request Feature](https://github.com/VidiPT89/iVidiSolitaire/issues)

## ✨ Features

- ✅ **Academy** — 7 strategy lessons in PT-PT and English, each with exercises on real positions, explained mistakes and stars
- ✅ **Coach at the table** — comments on your moves (missed reveals, emptying a column with no King, rushing the foundations) and explains every hint
- ✅ **Game Center** — signs in at launch; leaderboards for high score, fastest win and total wins, plus 8 achievements
- ✅ **Winnable deals** — a built-in solver only deals games that have a solution (can be turned off)
- ✅ **Daily challenge** — one deal a day, the same for everyone, with a calendar, a streak and a separate save
- ✅ **Where did it go wrong?** — takes you back to a position that could still be won and shows the way on
- ✅ Restart the deal at any time, or replay one you've won
- ✅ The Academy suggests a lesson based on the coach's recent warnings
- ✅ Classic Klondike rules — draw 1 or draw 3 (with a fanned three-card waste), unlimited or limited (1–5) passes through the deck
- ✅ Tap a card to play it to the best spot, or drag it — cards fly between piles, including the deal, undo and auto-complete
- ✅ Drop targets light up while dragging; invalid drops glide back to where they came from
- ✅ Smart hints that point at both the card and where it goes (or at the stock), always in line with the coach, and "no moves left" detection that looks ahead
- ✅ Auto-complete as soon as the game is decided, even with cards left in the stock
- ✅ The game and its undo history (last 100 moves) survive closing the app
- ✅ Long columns squeeze to fit the screen; dedicated landscape layout with a side toolbar
- ✅ Redesigned cards (pip layouts on large screens), four table themes, five card backs and an optional four-colour deck
- ✅ Sound effects and haptics (each can be turned off), left-handed mode
- ✅ Statistics: games, wins, win rate, streaks, best/average time, best score, fewest moves — with a reset option
- ✅ Win celebration with personal-best badges
- ✅ PT-PT / English, Light/Dark/System, VoiceOver labels and announcements, Reduce Motion
- ✅ Universal app — iPhone and iPad, portrait and landscape, with keyboard shortcuts (⌘Z undo, H hint, F finish, Space draw, ⌘N new game)

## 🛠️ Tech Stack

| Category   | Technology          |
|------------|----------------------|
| Language   | Swift                |
| UI         | SwiftUI              |
| State      | Combine / ObservableObject |
| Persistence| UserDefaults (Codable) |
| IDE        | Xcode                |

## 🚀 Quick Start

### Prerequisites
- Xcode 16+
- iOS 17+ simulator or device

### Installation
```bash
git clone https://github.com/VidiPT89/iVidiSolitaire.git
cd iVidiSolitaire
open iVidiSolitaire.xcodeproj
```

Build and run on any iPhone or iPad simulator/device.

## 📖 Usage

- Tap the stock pile to draw cards into the waste pile.
- Tap a card to send it to the best destination, or drag it (with any cards on top of it) onto another pile.
- Use the toolbar to undo, request a hint, finish a solved board automatically, or start a new game.
- Open Settings to change winnable deals, draw mode, passes through the deck, four-colour deck, table theme, card back, left-handed mode, sounds, haptics, language and appearance.

## 🧪 Testing

The Klondike rules (move validation, scoring, hints, stuck detection, auto-complete planning) are pure functions in `KlondikeRules.swift`, covered by the `iVidiSolitaireTests` unit tests, together with `GameModel` tests (undo, clock, saved games, stats, auto-complete) that run against an isolated `UserDefaults` suite:

```bash
xcodebuild -project iVidiSolitaire.xcodeproj -scheme iVidiSolitaire -destination 'platform=iOS Simulator,name=iPhone 17' test
```

`AdvisorTests` plays whole games to check the hint, the coach, the solver and "no moves left" against each other: a hint is never criticised, never loops, and a game is never called lost if the solver can win it.

The project is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen) from `project.yml` (`xcodegen generate`).

## 🔒 Privacy

No accounts, analytics, ads or tracking. See [PRIVACY.md](PRIVACY.md).

## 📄 License

Distributed under the MIT License. See [LICENSE](LICENSE) for details.

## 👨‍💻 Author

**David Arsénio Martins**
🌐 Website: [ividi.dev](https://ividi.dev)
🐙 GitHub: [@VidiPT89](https://github.com/VidiPT89)

## 🤝 Contributing

Contributions, issues and feature requests are welcome. Feel free to check the [issues page](https://github.com/VidiPT89/iVidiSolitaire/issues).

---

<p align="center">Developed by <a href="https://ividi.dev">David Arsénio Martins</a></p>
<p align="center">⭐ Star this repo if you like it!</p>
