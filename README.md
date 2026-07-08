# AppEraser

[![Build](https://github.com/ARXNDEV/MAC-APP-ERASER/actions/workflows/build.yml/badge.svg)](https://github.com/ARXNDEV/MAC-APP-ERASER/actions/workflows/build.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A production-grade native macOS uninstaller. Drag an app onto the window (or the
Dock icon) and AppEraser finds every file the app left behind and removes all of
them — not just the `.app` bundle.

## Install

**Requirements:** macOS 13 Ventura or later (Apple Silicon and Intel both supported).

1. Download the latest `AppEraser-x.y.z.dmg` from
   [**Releases**](https://github.com/ARXNDEV/MAC-APP-ERASER/releases/latest).
2. Open the DMG and drag **AppEraser** into **Applications**.
3. First launch: the app is not notarized by Apple, so macOS will warn you.
   **Right-click AppEraser → Open → Open**. If macOS still refuses, go to
   **System Settings → Privacy & Security** and click **Open Anyway**, or run:

   ```sh
   xattr -cr /Applications/AppEraser.app
   ```

Prefer building from source? See [Build & package](#build--package) below — it
takes one command.

## Usage

1. Open AppEraser.
2. Drag any app from `/Applications` onto the window (or the Dock icon), or
   press ⌘O to pick one.
3. Review the list of files it found — everything is shown with its size and
   location before anything is touched.
4. Click **Move to Trash** (default, recoverable) or enable
   **Delete permanently** for immediate removal (asks for confirmation).

## Features

- **Complete removal** — scans all standard leftover locations:
  - `~/Library`: Application Support, Caches, Preferences (incl. ByHost), Logs,
    Containers, Group Containers, Saved Application State, WebKit, HTTPStorages,
    Cookies, LaunchAgents, Application Scripts, Autosave Information
  - `/Library`: Application Support, Caches, Preferences, LaunchAgents,
    LaunchDaemons, PrivilegedHelperTools
  - `/Users/Shared`, hidden dotfolders in home (e.g. `~/.anydesk`)
  - Crash reports in `~/Library/Logs/DiagnosticReports`
  - Installer receipts in `/var/db/receipts` (+ `pkgutil --forget` on admin cleanup)
- **Safe matching** — folders must match the app name exactly; files must contain
  the bundle ID. This prevents unrelated files from ever being matched.
- **Safety guards**
  - Refuses to touch apps in `/System` and refuses to delete itself.
  - Items go to the **Trash** by default (recoverable). "Delete permanently"
    requires an explicit confirmation dialog.
  - Running apps are asked to quit gracefully, then force-quit after 3 s.
  - Every item is listed with size before anything is deleted; select/deselect
    individually, Select All / Deselect All, Reveal in Finder via right-click.
- **Admin cleanup** — items in system locations that fail get a
  "Remove with Admin Rights…" button (password prompt); results are verified
  against the filesystem afterwards.
- **Audit log** — every removal is recorded in `~/Library/Logs/AppEraser/AppEraser.log`.
- **Universal binary** — runs natively on Apple Silicon and Intel, signed with
  hardened runtime.

## Build & package

```sh
./build.sh          # run tests, build build/AppEraser.app (universal)
./build.sh test     # run the scanner test suite only
./build.sh dmg      # tests + app + distributable build/AppEraser-<ver>.dmg
```

Requires only the Xcode Command Line Tools (`xcode-select --install`).

Signing: defaults to ad-hoc (fine for local use). For distribution to other
Macs, set `CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"`
before building, then notarize the DMG with `xcrun notarytool`.

To install locally: copy `build/AppEraser.app` into `/Applications`.

## Testing

`Tests/main.swift` builds a fixture directory tree (fake app bundle + fake
leftovers + decoy files) and asserts the scanner finds exactly the right set —
27 assertions covering matches, non-matches, receipts, sorting, and the
protection rules. The scanner takes injectable roots (`ScanRoots`) so tests
never touch the real disk.

## Source layout

- `Sources/Scanner.swift` — leftover discovery, size calculation, protection rules
- `Sources/Model.swift` — app state, deletion pipeline, quit/force-quit, logging, admin retry
- `Sources/ContentView.swift` — SwiftUI UI (drop zone → results → summary/blocked)
- `Sources/AppEraserApp.swift` — entry point, Dock-drop handling, menu commands
- `scripts/make-icon.swift` — renders the app icon programmatically
- `Tests/main.swift` — scanner test suite

Note: this toolchain (Command Line Tools without full Xcode) cannot expand
SwiftUI's `@State` macro, so view state lives in the `ZapModel` observable
object instead.
