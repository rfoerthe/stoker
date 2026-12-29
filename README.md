<div align="center">

<img src="Artwork/AppIcon.png" alt="Stoker app icon" width="128" height="128">

# Stoker

**Understand, edit and control background services on your Mac.**<br>
All `launchd` agents and daemons in one window, with an editor, status and logs.<br>
Protected system services stay untouched.

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)](#requirements)
[![Swift 5.10+](https://img.shields.io/badge/Swift-5.10%2B-F05138?logo=swift&logoColor=white)](https://www.swift.org)
[![UI: SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0A84FF)](#development)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

[Features](#features) ·
[Installation](#installation) ·
[build.sh](#buildsh) ·
[Releases](#releases) ·
[Data](#data) ·
[Development](#development)

<br>

<img src="doc/screenshots/main-window.png" alt="Main window with service list, editor and XML preview" width="860">

</div>

---

## Why Stoker?

macOS uses `launchd` to run programs in the background: updaters, backups, databases, your
own scripts. They are controlled through scattered plist files and the `launchctl` command.
Stoker shows these services in one place, explains their state and checks changes
before they take effect.

- 🗂️ **Everything in view** – services from your account, global services, macOS and Homebrew, with search, filters and favorites.
- ✏️ **An editor instead of handwritten XML** – a form with a live preview of the XML file and warnings about mistakes.
- 🚦 **Clear status** – running, ready, stopped or failed, with PID and exit code.
- 🗓️ **Schedules** – pick dates, use cron expressions, import and export crontabs.
- 🚪 **Login items** – see, add and remove what macOS opens after you log in.
- 🔒 **Careful by design** – services that belong to macOS or an app bundle are read-only. Administrator rights are requested only when needed.
- ✨ **Optional assistant** – ask a local or external AI model about a service, only after you approve the request.
- 🌍 **English and German** – switch while the app is running.
- 🍏 **Native** – SwiftUI and AppKit, no external packages, light and dark mode.

## Features

### Service types

| Domain | Location | Editable |
|---|---|---|
| User Agents | `~/Library/LaunchAgents` | yes |
| Global Agents | `/Library/LaunchAgents` | with administrator approval |
| Global Daemons | `/Library/LaunchDaemons` | with administrator approval |
| System Agents and Daemons | `/System/Library/LaunchAgents` and `/System/Library/LaunchDaemons` | no |
| Homebrew | `/opt/homebrew/opt` or `/usr/local/opt` | yes, as a personal copy |
| Custom Agents and Daemons | files and folders you choose | depends on the location |
| Templates | the app's data folder | yes |

Services inside an app bundle are listed too, but are read-only. You can create and edit an
independent copy of any protected service the app can read.

### Editing

- **Form and XML side by side** – the preview follows every change to the draft.
- **Validation** – Stoker reports problems such as missing labels, programs that can't be executed and invalid paths.
- **Key palette** (⇧⌘P) – search for more `launchd` keys and add several at once.
- **Schedule** – calendar dates, a fixed interval or a cron expression.
- **Templates** – use `#Label#` as a placeholder for the new service's label.
- **Open in Xcode** – for editable services, if Xcode is installed.
- **Homebrew** – changes go into a personal copy. The package's own file stays unchanged.

### Controlling services

| Action | Effect |
|---|---|
| **Load** | `launchd` knows the service and follows its start conditions. |
| **Unload** | Stops the service and keeps it from starting until it is loaded again. |
| **Start** / **Stop** | Starts or ends the process. A stopped service stays loaded and can start again. |
| **Reload** | Unloads the service and loads it again from the saved file. |
| **Restart** | Ends the process and starts it again right away. Changes to the file are not applied. |
| **Enable** / **Disable** | Sets whether macOS may load the service. This takes precedence over the file. |

You can also pause and resume running processes or send them a signal. Before stopping a
process or sending a signal, Stoker checks the PID again so that no other process is
hit. After loading, unloading or stopping, the app waits until the new state is confirmed.

### Crontab

Stoker creates services from the lines of a crontab and exports service schedules as
crontab files. The installed crontab stays unchanged.

### Login items

Under “Tools”, Stoker shows the apps, documents and folders that macOS opens after you log in,
the same list as “Open at Login” in System Settings. You can add and remove entries. The files
themselves stay untouched. The first time, macOS asks whether Stoker may control System Events.

### Logs and monitoring

The “Logs” tab shows output, error output and messages from `launchd`. If you like,
Stoker notifies you about changes to service files and shows favorites in the menu bar.
Both work only while the app is running.

### App updates

Stoker checks [GitHub releases](https://github.com/rfoerthe/stoker/releases) at launch and
once an hour. When a new version is available, click **Update** in the window banner or
**Download and Install** in **Settings › Updates**. Dismissing the banner hides that
version until the next launch. You can still install it from Settings.

In **Settings › Updates** you can also turn off automatic checks, check manually, include
beta releases and choose when to see release notes. Beta releases are off by default unless
you are running a beta. The notes include skipped versions. If you saw them before the
update, they won't appear again after the restart.

Stoker checks the download size and SHA-256 checksum, verifies the Developer ID team of
the disk image and app, checks the bundle identifier and version, and asks Gatekeeper to
assess both files. Stoker prompts you about unsaved edits before replacing the app and
restarting. If macOS refuses to launch the new app, Stoker swaps the old copy back.
In-app installation requires a Developer ID–signed copy in a writable folder. Other
builds and locations offer a link to the release on GitHub.

### Assistant

You can use:

- **Models on your Mac** through Ollama or LM Studio.
- **A subscription** through Claude Code or ChatGPT (Codex), without an API key.
- **An API key** for OpenAI, Gemini, Perplexity or a custom server with an OpenAI-compatible API.

Start with one of the suggested questions or ask your own. Before each question you see
exactly what will be sent: the file path, service definition, validation messages and chat
history. Changes the model suggests only affect the draft at first.

For a subscription, install [Claude Code](https://code.claude.com/docs/en/setup) or the
[Codex CLI](https://learn.chatgpt.com/docs/codex/cli) and sign in there once with
`claude auth login` or `codex login`. If the program is missing, the assistant says so and links
to the installation guide. Stoker runs the installed program in the background and
never reads your credentials. It also asks the program for the models of your plan and lists
them in the model menu. Questions count toward the usage limits of your plan. The model
gets no tools, so it can't read files or run commands. Codex adds your personal instructions
from `~/.codex/AGENTS.md`, which Stoker shows before sending. Each provider's own terms apply.

<details>
<summary>Keyboard shortcuts</summary>
<br>

| Action | Shortcut |
|---|---|
| New Service | ⌘N |
| From Clipboard | ⇧⌘N |
| Open File | ⌘O |
| New Window | ⌥⌘T |
| Save Changes | ⌘S |
| Export Copy | ⇧⌘S |
| Search | ⌘F |
| Show Filters | ⌥⌘F |
| Refresh List | ⌘R |
| Open Key Palette in Editor | ⇧⌘P |
| Start Service | ⇧⌘T |
| Copy XML | ⇧⌘C |
| Notes | ⌥⌘N |
| Delete Job Definition | ⌘⌫ |
| Settings | ⌘, |

</details>

## Installation

### Requirements

- macOS 14 or later
- Apple Silicon for the prebuilt app

### Download

1. Download `Stoker-<version>.dmg` from the [latest release](https://github.com/rfoerthe/stoker/releases/latest).
2. Open the DMG and drag Stoker to the Applications folder.

The app is signed with a Developer ID and notarized by Apple.

### Building from source

You need Xcode with Swift 5.10 or later. In the project folder:

```bash
CONFIGURATION=release ./build.sh
ditto target/release/Stoker.app /Applications/Stoker.app
open /Applications/Stoker.app
```

Quit Stoker first if it is already running.

### build.sh

The script builds the app, assembles `Stoker.app` and signs the bundle ad hoc. You can call
it from any folder. Everything it creates is in `target`:

```text
target/
├── debug/      Stoker.app for development, plus test files
├── release/    optimized Stoker.app
└── dist/       DMG and checksum for sharing
```

The `swiftpm` folders in `debug` and `release` hold intermediate files that speed up the next build.

| Command | Effect |
|---|---|
| `./build.sh` | debug build for development in `target/debug` |
| `CONFIGURATION=release ./build.sh` | optimized build for everyday use in `target/release` |
| `./build.sh --test` | runs the tests; further options go to `swift test` |
| `./build.sh --dist` | signed and notarized DMG for sharing, see [Releases](#releases) |
| `./build.sh --clean` | deletes `target` with all apps and DMGs, without building |
| `./build.sh --help` | shows the options |

To rebuild everything from scratch:

```bash
./build.sh --clean && CONFIGURATION=release ./build.sh
```

- **Architecture** – the script builds for your Mac's own processor, not a universal app. DMGs are always built for Apple Silicon.

> [!NOTE]
> Without `--dist`, the app is signed ad hoc and meant for your own Mac. Sharing it without a
> Gatekeeper warning requires a Developer ID signature and notarization by Apple, which
> `./build.sh --dist` takes care of.

<details>
<summary>“Invalid manifest” or “missing required module 'SwiftShims'” error</summary>
<br>

The project folder was copied or moved, and the compiler cache still points to the old
location. Delete the caches and build again:

```bash
./build.sh --clean && ./build.sh
```

</details>

## Releases

### Signed and notarized DMG

`./build.sh --dist` compiles the app from scratch for Apple Silicon, signs it with your
Developer ID and has Apple notarize both the app and the DMG. The apps in `target/debug`
and `target/release` stay unchanged. The result is in `target/dist`:

```text
Stoker-<version>.dmg
Stoker-<version>.dmg.sha256
```

| Option or variable | Effect |
|---|---|
| `--no-notarize` | only signs the DMG, without sending it to Apple |
| `--no-sign` | signs ad hoc, for trying out the DMG on your own Mac |
| `--install` | also quits the running app, copies the new one to `/Applications` and opens it |
| `SIGN_IDENTITY` | certificate to use; by default the first “Developer ID Application” in the keychain |
| `NOTARY_PROFILE` | keychain profile for `notarytool`; by default `general-notary` |
| `INSTALL_DIR` | target folder for `--install`; by default `/Applications` |

To install a signed build on your own Mac without sending it to Apple:

```bash
./build.sh --dist --no-notarize --install
```

If Stoker has unsaved changes, it asks about them before quitting. If it is still running
after a minute, the script stops without installing anything.

You need a paid Apple Developer account with a “Developer ID Application” certificate. Create
the notary profile once. The command asks for an app-specific password:

```bash
xcrun notarytool store-credentials general-notary --apple-id <apple-id> --team-id <team-id>
```

While the DMG is being built, a Finder window opens briefly. The script uses it to arrange the
icons, so macOS may ask whether the terminal is allowed to control Finder.

### Publishing on GitHub

1. Set the new version in `Info.plist` (`CFBundleShortVersionString`) and `Cargo.toml`.
2. In [CHANGELOG.md](CHANGELOG.md), turn “Unreleased” into an entry such as `## [1.0.0] - 2026-01-31` and add a new, empty “Unreleased” section above it.
3. Commit and push.
4. Build the DMG and publish it:

```bash
./build.sh --dist
./github-release.sh --dry-run   # only check and show what would happen
./github-release.sh             # set the tag v<version> and publish the release
```

`github-release.sh` checks the checksum, signature and notarization, compares the version with
the tagged commit and takes the release notes from the changelog. The release stays a draft
until GitHub confirms the checksums of the uploaded files. Versions with a hyphen, such as
`1.1.0-beta.1`, become pre-releases. The script needs the [GitHub CLI](https://cli.github.com)
(`brew install gh`, `gh auth login`).

## Data

> Stoker needs no account. Update checks and downloads contact GitHub without sending
> service data. You can turn off automatic checks in Settings. The optional assistant
> contacts the provider you select and asks for approval before sending a question.

```text
~/Library/Application Support/Stoker/
├── Templates/     templates
└── Homebrew/      personal copies of Homebrew services
```

- **Service files** stay where they are. Deleted definitions go to the Trash by default, and the associated program is kept.
- **Settings, notes and favorites** are stored by macOS under `de.foerther.stoker`.
- **API keys** for the assistant are stored in the keychain and are only used with the server address you entered them for. After a new build, macOS may ask for access again because the ad hoc signature changes.
- **Subscriptions** are managed by Claude Code and Codex. Stoker only remembers the program path and model.
- **Conversations** with the assistant are not saved.

## Development

```bash
./build.sh --test                              # all tests
./build.sh --test --filter StopCommandTests    # one test class
./build.sh && open target/debug/Stoker.app     # build and launch the app
```

The tests don't control real services and don't request administrator rights.
Plain `swift build` and `swift test` also work, but they create a separate `.build` folder and
don't update `Stoker.app`. For VS Code, set `swift.buildPath` to `target/debug/swiftpm`. Other
editors that use SourceKit-LSP read the folder from `.sourcekit-lsp/config.json`.

You can save the main window as an image to check it. It shows the real services on your Mac,
so review it before sharing:

```bash
target/debug/Stoker.app/Contents/MacOS/Stoker --screenshot shots/main.png
# Preview a banner in a debug build without checking GitHub or installing anything
STOKER_SIMULATE_UPDATE=1.2.0 target/debug/Stoker.app/Contents/MacOS/Stoker --screenshot shots/update.png
```

`swift Artwork/CreateIcon.swift` regenerates the app icon `Stoker.icns`. The screenshot
above shows made-up sample services.

The source code is in `Sources/Stoker`. See [AGENTS.md](AGENTS.md) for the structure, safety
rules and conventions.

## License

Stoker is released under the [MIT License](LICENSE).
