# Pocket

iOS hub that builds several independent apps into one.

A free Apple ID allows only three self-signed apps on a device. Pocket takes one slot and holds all the others. Each app keeps its own repository and history, and connects through one Swift protocol, `HubModule`.

[Українська версія](README.uk.md)

## Apps in the hub

| App | Purpose |
|---|---|
| [NutriPlan](https://github.com/maksym-hrytsenko/nutriplan) | Food diary and meal planning with AI estimates |
| [Lexi Reader](https://github.com/maksym-hrytsenko/lexi-reader) | English books with word meanings in context |
| [Puzzle Mate](https://github.com/maksym-hrytsenko/pocket-puzzle) | Finds where a jigsaw piece belongs |
| [Tally](https://github.com/maksym-hrytsenko/tally) | Habit tracker |
| [20·20·20](https://github.com/maksym-hrytsenko/pocket-twenty) | Eye and walking breaks |

## How it works

```mermaid
flowchart LR
    A[App repositories] --> S[Sync and contract check]
    K[pocket-kit<br/>HubModule contract] --> S
    S --> G[Generate Xcode project,<br/>module registry and icon]
    G --> B[Build and sign]
    B --> I[iPhone]
```

`make weekly` runs the whole process. A free signature lasts seven days, so the hub also reminds about the next reinstall; app data is kept.

## What the hub provides

- **Navigation** and deep links: `pockethub://<app>/<screen>`.
- **Notifications** isolated by app, with a tap opening the right screen.
- **Settings** declared by each app and drawn by the hub.
- **Storage** separated by app.
- **Widgets** from all apps in one generated extension.
- **Localization** in English, Ukrainian and Russian.

## Tech stack

Swift, SwiftUI, WidgetKit, Swift Package Manager, XcodeGen, Python and Make for build automation.

## Run it

Requires macOS with Xcode 26+, `xcodegen`, `gh`, `python3`, an Apple ID added to Xcode and an iPhone in Developer Mode.

```bash
git clone https://github.com/maksym-hrytsenko/pocket.git && cd pocket
cp Config/Local.xcconfig.example Config/Local.xcconfig   # Team ID and bundle ID prefix
cp Config/Local.mk.example Config/Local.mk               # iPhone name, optional
make weekly
```

| Command | What it does |
|---|---|
| `make weekly` | Sync from GitHub, build, install |
| `make local` | The same from local working copies |
| `make build` | Simulator build from synced modules |
| `make status` | Installed commits and signature expiry |
| `make new-module ID=habits NAME="Habits" GITHUB=1` | New app from the template, with its own repository |

Documentation (in Ukrainian): [architecture and contract](docs/ARCHITECTURE.md), [adding an app](docs/ADDING_AN_APP.md).
