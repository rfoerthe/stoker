# AGENTS.md

Stoker is a native macOS app (SwiftUI and AppKit, macOS 14 or later) for managing `launchd` services. It reads, validates, edits, loads and stops agents and daemons, including those from Homebrew. It also offers crontab import and export, logs and an AI assistant. The project uses Apple frameworks only and no external packages.

**The app controls real system services.** Read [Safety rules](#safety-rules) before changing anything about saving, loading, stopping or deleting.

## Project language

Keep all project files in English, whatever language you use to talk to the user. This covers:

- documentation such as `README.md` and `AGENTS.md`, including screenshots
- code comments, identifiers, and test names and messages
- script output and build errors
- commit messages, branch names, issues, and pull requests and their templates

The only exception is the app's own interface, which stays bilingual in German and English. See [Interface text](#interface-text), also for the German strings that serve as internal keys.

## Commands

```bash
./build.sh                                    # target/debug/Stoker.app, signed ad hoc
./build.sh --test                             # all tests, under 30 s after compiling
./build.sh --test --filter StopCommandTests   # one test class
CONFIGURATION=release ./build.sh              # target/release/Stoker.app
./build.sh --dist --no-notarize               # signed DMG in target/dist, nothing is sent to Apple
./build.sh --clean                            # deletes target, does not build
open target/debug/Stoker.app
target/debug/Stoker.app/Contents/MacOS/Stoker --screenshot shots/main.png
```

- All build output belongs in `target/debug`, `target/release` or `target/dist`. Use `build.sh` instead of plain `swift build` and `swift test`, which create a separate `.build` folder. `build.sh` also passes `--disable-sandbox`, so it works inside an agent sandbox.
- `--screenshot` renders the main window as a PNG and exits. Use it to check UI changes visually. Run `./build.sh` first. The images show real services on the Mac and don't belong in the repository.
- `build.sh` overwrites the app in `target/debug` or `target/release`. Quit an app running from there first.
- If `build.sh` reports `Invalid manifest` with `was compiled with module cache path` or `missing required module 'SwiftShims'`, the project folder was copied or moved. Run `./build.sh --clean` and build again.
- `--dist` builds the release DMG: Developer ID, hardened runtime, notarization by Apple. It leaves the apps in `target/debug` and `target/release` alone. The hardened runtime needs `Stoker.entitlements`, otherwise the app can no longer control Finder and System Events.
- Only run `./build.sh --dist` without `--no-notarize` or `--no-sign`, and `github-release.sh` without `--dry-run`, on explicit request. They send the app to Apple and publish it on GitHub.
- `--install` quits the user's running app and replaces the one in `/Applications`. Only use it on explicit request.
- There is no linter or formatter.
- `README.md` describes `build.sh`, features and data locations for users. Keep it up to date. `doc/screenshots/` only shows made-up sample services.

`Cargo.toml`, `build.rs` and `runner.rs` are only a shell that lets Craft Anything find the build. Application code belongs in Swift. A new resource outside `Resources/*.lproj` must be copied in `build.sh` and listed as `rerun-if-changed` in `build.rs`.

## Structure

The product and the Swift module are both called `Stoker` (`Sources/Stoker`, `@testable import Stoker`). For that reason the app delegate is called `StokerApp`: a type with the same name as its module makes qualified names ambiguous. User data is stored under `~/Library/Application Support/Stoker` (`appDataFolder`). Don't rename this folder, or users lose their templates and Homebrew definitions. The bundle identifier is `de.foerther.stoker`. The settings (`UserDefaults`) depend on it, including notes and favorites.

| File | Responsibility |
|---|---|
| `Stoker.swift` | Entry point, windows, menus, refresh timer, screenshot mode |
| `Model.swift` | `Desk` (central state), `Finding` (validation findings), `Filters`, `ServiceTransition` |
| `Actions.swift` | `Disk`, save dialog and `Desk` flows: refresh, create, save, delete, run |
| `Services.swift` | `Domain`, `Service`, inventory, `launchctl` scripts, administrator authorization |
| `ServiceActions.swift` | Which action is allowed when, and why not (`restriction(for:)`) |
| `DefinitionProtection.swift`, `Homebrew.swift` | Write protection and personal Homebrew definitions |
| `Workspace.swift`, `Detail.swift`, `Editors.swift` | Main view, detail area, form and property editor |
| `Tools.swift` | Sheets for creating, importing, notes and changes, plus filters |
| `Settings.swift`, `PreferencesWindow.swift` | Settings and built-in help (`HelpTopic`, `HelpPanel`) |
| `LoginItems.swift` | “Open at Login” list, read and changed through System Events |
| `Cron*.swift`, `Schedule*.swift`, `Logs.swift`, `Assistant*.swift` | The respective feature |
| `Language.swift` | Language selection and `L(_:_:)` |

- Each main window has its own `Desk`, which is `@MainActor`. `Services` works synchronously, so it is called from a background queue and the result goes back to the main queue.
- `launchd` applies changes with a delay. An action only counts as successful once `ServiceTransition` confirms it in a new scan. Don't run the command again while waiting.
- Window tabs are deliberately disabled everywhere.

Limits that are easy to break:

- `StartInterval` accepts 1 to 4,294,967,295 seconds, `ThrottleInterval` 0 to 4,294,967,295 seconds.
- Calendar values: minute 0–59, hour 0–23, day 1–31, weekday 0–7. Months start at 1 in cron expressions, while the validation of service files also accepts 0.
- A cron expression can create at most 10,000 calendar entries.
- The log view keeps the last 256 KiB. Clearing it never deletes the file.

## Safety rules

While developing:

- Without an explicit request, don't run commands that change real services: no `launchctl bootstrap`, `bootout`, `kickstart`, `enable`, `disable`, `stop` or `kill`, no `brew services start/stop/restart`, no `sudo`. Read-only commands such as `launchctl print` are fine.
- Don't add or remove real login items either. Reading them is fine.
- Don't write to `/Library/Launch*`, `~/Library/LaunchAgents` or `~/Library/Application Support/Stoker`.

The code must keep these guarantees:

- Protected definitions (macOS, app bundles, the Server app, Homebrew services that can't be assigned) are never modified, not even with administrator rights. `Service.protection` decides.
- Values in shell scripts always go through `quoted(_:)`. Programs are started through `run(_:_:)` with an argument list.
- Only `authorize(_:)` obtains administrator rights. `launchctl` uses them for daemons only. Global agents are written with these rights but loaded in the user's context.
- Before a stop or signal, the script checks the PID again **after** authorization, so that no successor process is hit.
- Before overwriting, the file contents are compared with the last version read. Writes are atomic, and new files never overwrite existing ones.
- Login items are addressed by their full path, passed as a script argument. By name only if the path is missing and the name is unique. A change only counts once the list confirms it.
- “Saved but not applied” remains a separate state (`SaveOutcome.savedButNotApplied`).
- Homebrew package files stay untouched. Changes go into the personal definition, and the label is fixed.
- Every function with side effects, including dialogs and network requests, does nothing in `snapshotMode`.
- The assistant only sends after the user has approved the preview, follows no redirects and allows HTTP for localhost only. API keys are stored only in the macOS keychain, never in `UserDefaults`, and are only valid for the server address they were entered for. Conversations stay in memory.
- Subscriptions (`AssistantSubscriptions.swift`) only run the vendor's unmodified, installed program. Never read, store or offer to enter its credentials. The model gets no tools and no personal add-ons, the text goes through standard input, and the program runs in an empty folder. `--restricted` has to stay: without it, Claude Code attaches files that a service definition mentions as `@path`. If a tool doesn't support these limits, refuse to use it.

## Interface text

- Every visible text is written directly in the code in German and English: `L("Sichern", "Save")`. There is no `Localizable.strings`. This also applies to error messages, shell output and accessibility help shown in the app.
- Text in `Info.plist` is also maintained in both `Resources/*.lproj/InfoPlist.strings`.
- The language can change while the app is running. Don't store translated text in constants or `static let`; use computed properties.
- German strings such as `"Läuft"`, `"Alle Dienste"` or `"Letzte Auswahl"` also serve as internal keys and are stored in users' settings. Don't change them. Translate them for display only, for example with `Filters.title(_:)`, and never compare against translated text.
- The German interface uses the informal “du” and real umlauts.
- If a feature's behavior changes, update the help in `Settings.swift` as well.

## Code style

- Swift 5 mode, four-space indentation. Older parts are written very compactly (`a:b`, several statements per line). New code uses common Swift spacing. Don't reformat existing code along the way.
- Comments are brief and explain why.
- Errors for users: `throw Problem(L(…, …))`.
- Prefer native controls and existing building blocks such as `GlyphButton`, `CapsuleButton` and `ToolFrame`.

## Tests

- XCTest in `Tests/StokerTests`, one file per topic. New logic and fixed bugs get a test.
- Tests never touch real services and never trigger an authorization. `Services.save` accepts `admin`, `user` and `runCommand` closures for this. Scripts are checked as text or run with `/bin/launchctl` replaced (example: `StopCommandTests`).
- Use made-up paths such as `/sample/example.plist` or a temporary directory that the test removes again.
- Settings: use a separate `UserDefaults(suiteName:)`. If a test does change `preferences` or `AppLanguage`, it restores the old value with `defer`.
- Compare interface text with `L(…, …)` so that tests pass in both system languages.
- UI tests render views in an `NSHostingView` without a visible window (example: `ServiceHelpTests`).

## Git

- Make code changes in a separate worktree with a `feature/<topic>` or `fix/<topic>` branch, for example `git worktree add .worktree-<topic> -b feature/<topic>`. Add the directory to `.git/info/exclude`, because `.gitignore` only covers `.worktree/`.
- The version is in `Info.plist` and `Cargo.toml` and must match. Add changes that users notice to “Unreleased” in `CHANGELOG.md`; the release notes come from there. `README.md` describes the release steps.
- Commit messages: one imperative sentence without a prefix or trailing period that describes the effect for users. Example: `Add contextual pause and resume controls beside the service PID`.
- Before finishing, `./build.sh` and `./build.sh --test` pass. UI changes also need a screenshot check.
- Don't commit `.build/`, `target/` or `shots/`.
