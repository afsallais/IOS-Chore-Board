# Chore Board for iPhone

The iPhone app for [Trash-Removal](https://github.com/afsallais/Trash-Removal). It reads and writes the same Firebase data as the web board, so a duty marked done in one shows up in the other.

<p>
<img src="docs/screenshots/1-board.png" width="200" alt="Board">
<img src="docs/screenshots/light-2-schedule.png" width="200" alt="Schedule, light theme">
<img src="docs/screenshots/6-shopping.png" width="200" alt="Shopping list">
<img src="docs/screenshots/light-7-costs.png" width="200" alt="Shared costs, light theme">
</p>

**On Android?** See [android/README.md](android/README.md).

## Install from Windows (no Mac or Xcode)

1. Open **Actions → iOS build**, pick the newest green run, and download **ChoreBoard-ipa** under *Artifacts*. Unzip it to get `ChoreBoard.ipa`.
2. Install [Sideloadly](https://sideloadly.io) on the PC, along with the iTunes and iCloud versions its site links to.
3. Connect the iPhone by USB, drop `ChoreBoard.ipa` into Sideloadly, enter your Apple ID and press **Start**.
4. On the iPhone, trust your Apple ID under **Settings → General → VPN & Device Management**, and switch on **Settings → Privacy & Security → Developer Mode**.

With a free Apple ID the app stops opening after 7 days until it is installed again over the old one. Sideloadly can do this automatically while the PC is on. A paid Apple developer account extends this to a year.

Needs iOS 17 or later. Artifacts expire after 90 days; use **Run workflow** to build a new one.

## Share it and get push alerts

With a paid Apple developer account, GitHub can send the app to TestFlight. See [docs/TESTFLIGHT.md](docs/TESTFLIGHT.md).

## Only in the iPhone app

Shopping list, shared costs with reminders, away dates, the widget, "Mark as done" on notifications and the light theme. Shopping, costs and away dates need [one Firebase rule](docs/FIREBASE-RULES.md). Away dates swap trash weeks as ordinary reassignments, so the web board and Android show the right person too.

## Differences from the web board

- It checks for changes every 30 seconds while open, rather than instantly.
- "Trash is full" push alerts only arrive in the TestFlight version. Any version can send them, and can remind you on your own duty days.

## How it's built

| Path | What it is |
|---|---|
| `App/` | SwiftUI screens |
| `Core/` | Rotation rules, points and the Firebase client, with tests |
| `Widget/`, `Shared/` | The widget, and what it has in common with the app |
| `UITests/` | Taps through the app with made-up people |
| `project.yml` | XcodeGen turns this into the Xcode project during the build |
| `emulator/` | Local Firebase used by the tests; the tests never touch live data |

The rotation tests compare the app with answers from the web board's own code. If the rotation rules in `index4.html` change, regenerate them with `tools/make-rotation-fixture.js`.
