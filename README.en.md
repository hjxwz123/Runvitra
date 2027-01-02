<div align="center">

<img src="assets/logo/icon-512.png" width="132" height="132" alt="Runvitra app icon">

# Runvitra

**A task manager for macOS: the workflow of a task manager and everything Activity Monitor shows,<br>in one quiet, refined window.**

[![Release](https://img.shields.io/github/v/release/hjxwz123/Runvitra?label=release)](https://github.com/hjxwz123/Runvitra/releases/latest)
[![CI](https://github.com/hjxwz123/Runvitra/actions/workflows/ci.yml/badge.svg)](https://github.com/hjxwz123/Runvitra/actions/workflows/ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
![Swift 6.1](https://img.shields.io/badge/Swift-6.1-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-Canvas-0A84FF)
![Universal](https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-5E5CE6)
![No permanent privileged service](https://img.shields.io/badge/permanent%20privileged%20service-none-34C759)
[![License: AGPL-3.0](https://img.shields.io/badge/license-AGPL--3.0-A42E2B)](LICENSE)

[Website](https://hjxwz123.github.io/Runvitra/) · [Download](https://github.com/hjxwz123/Runvitra/releases/latest) · [Changelog](CHANGELOG.md)

[简体中文](README.md) · **English**

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/en/hero-dark.png">
  <img src="docs/images/en/hero-light.png" alt="Runvitra showing the Processes page and the Performance page">
</picture>

## Why Runvitra

- **One process page for everything.** Task Manager's *Processes* and *Details* and Activity Monitor's seven tabs are a single page. A row of live tiles across the top (Overview, CPU, Memory, Energy, Disk, Network, GPU) shows whole-system numbers and doubles as a "lens" that switches the columns. The same table can be grouped by type, flat, or a process tree, with the inspector on the right.
- **Complete.** Per-process compressed memory, Mach ports, packets and listening ports; *Applications in last 12 hours*, Sample Process, Spindump, System Diagnostics, Send Signal, Dock icon graphs and floating windows; plus **fan speeds, temperatures and fan control**.
- **Honest.** Every number is either measured or clearly marked *waiting for first sample*, *no permission* or *not supported*. Nothing that couldn't be read is shown as 0, and nothing is estimated.
- **Stays out of the way.** The close button only closes the window: Runvitra keeps working in the menu bar, and you quit it from the menu bar icon. Changing pages or closing or covering the main window keeps system and per-process sampling at the selected speed and lens intervals. Hidden main views stop redrawing. Pausing history leaves live monitoring active and excludes deltas that span the pause. The process table is a native AppKit table that only redraws the cells whose value changed. It updates every 2 seconds by default; change that in Settings.
- **Safe by default.** No kernel extension or permanently installed background service. Only an explicitly activated fan curve keeps the privileged helper running for the session. Spindump and System Diagnostics ask for your administrator password through the standard macOS dialog every time. Fan control does too, unless you turn on *Passwordless Fan Control*: you authorize once, and Runvitra installs a small helper that accepts only fan commands and only from administrator accounts. Quit and Force Quit are separate actions, and the PID and start time are checked again before any signal is sent.
- **Your data stays on your Mac.** No analytics. History lives in `~/Library/Application Support/Runvitra`. The only network request is *Check for Updates*: when you click it (or turn on automatic checks) Runvitra asks GitHub once for the latest version, and sends nothing about your Mac.
- **Matches your Mac.** It uses the system sidebar and toolbar, with the traffic lights at the top of the sidebar and nothing underneath them. Light and dark follow the system by default, or can be fixed; the accent colour is yours to pick. The interface is in English and Simplified Chinese: it follows your macOS language, or you can choose one in Settings.

## Features

| Page | What you get |
| --- | --- |
| **Processes** | Seven lenses that switch the columns, default sort and bottom summary chart; three layouts: grouped by type (including in-bundle helpers and system WebKit content, graphics and networking processes with a verified host app), flat list, and process tree. 40+ columns including a CPU trend sparkline, memory, disk, network, GPU, **listening ports**, PID and parent. The filter menu matches Activity Monitor's *View* menu; the inspector has Overview, Memory, Statistics, and Files & Ports tabs. |
| **Performance** | A row of device tiles (CPU, memory, GPU, fans, every disk, every network interface, content cache) with live sparklines; pick one for its chart and details. Rates and totals are kept apart, as are whole-system and per-process numbers. |
| **Fans** | Current, minimum, maximum and target speed of every fan, auto or manual, plus the hottest and average temperature sensor. Automatic, fixed, full speed and editable fan curves. Release the slider to set a speed. Save independent or linked fan settings as presets and switch from the menu bar. |
| **App history** | Per-app CPU time, disk, network and energy that Runvitra itself recorded. Choose a time range or clear it; the toolbar shows whether recording is on and how much time was actually covered. |
| **Startup items** | launchd login items and agents that can be identified reliably. Runvitra's own login item is in *Settings › General* (with an optional menu-bar-only start); everything else links to *System Settings › Login Items & Extensions*. |
| **Users** | Logged-in users next to accounts that only own background processes, with resources totalled per user. |
| **Services** | launchd services and their state, per user and system-wide. Read-only. |
| **Settings** | Inside the main window (<kbd>⌘,</kbd>). Language (system / English / 简体中文), appearance (system / light / dark, nine accent colours, four built-in icons or a local PNG, JPEG, HEIC, TIFF, ICNS or WebP image for the app and running Dock icon), launch at login and what the close button does, update speed, menu bar and Dock icons, passwordless fan control, app history, alerts and updates. The chosen image stays on your Mac; Finder continues to show the packaged default icon. |
| **About** | Version, *Check for Updates*, and links to the repository, issues and licence. |
| **Menu bar** | A tray icon with four styles (icon, CPU %, CPU + memory, CPU graph). The panel shows CPU, memory, network and disk tiles, fan speeds and mode switching, the battery and the top processes, with *Open Runvitra*, *Settings* and *Quit*. |
| **Battery** | A battery icon filled to the actual charge and coloured by level (green on power; on battery green above half, yellow below, orange under 20%, red under 10%), with a bolt while charging and a plug when it's on power but not charging (optimized charging or a charge limit). Whether it's charging comes from the current the battery controller reports, and it updates as soon as you plug in or unplug; the Energy lens also shows battery power, cycle count and temperature. |

<details>
<summary><b>Activity Monitor parity: what's included and what macOS doesn't allow</b></summary>

| Activity Monitor | Runvitra |
| --- | --- |
| CPU tab: % CPU, CPU time, threads, idle wake-ups, GPU, kind, PID, user | ✅ |
| Memory tab: memory, compressed memory, Mach ports, purgeable, real and peak memory; memory pressure chart | ✅. Compressed memory, ports and purgeable come from the system's `top`. **Virtual memory is left out on purpose**: it is address space a process has reserved (including the system shared cache every process maps). On Apple silicon even ordinary apps show hundreds of GB or more than 1 TB, which says nothing about memory actually used |
| Energy tab: energy score, CPU power and energy, preventing sleep, sandbox | ✅. The score is `top`'s POWER value. Apple doesn't publish the *Energy Impact* formula, so Runvitra doesn't call it that |
| Disk and Network tabs: bytes, packets, rates, data/IO and data/packets charts | ✅. Per-process network comes from the system's `nettop` |
| GPU tab and GPU History window | ✅. Uses the driver's per-client GPU time |
| Cache tab | ✅ As the *Content Cache* tile on the Performance page, read through `AssetCacheManagerUtil` |
| View menu: All, Hierarchy, My, System, Other User, Active, Inactive, Windowed, GPU, Selected processes | ✅ |
| View menu: Applications in last 12 hours | ✅ Recorded by Runvitra itself; quit apps show when they last ran, with a note on how much of the 12 hours Runvitra actually covered |
| Inspector, Sample Process, Send Signal, Quit and Force Quit | ✅ (your own processes) |
| Spindump, System Diagnostics | ✅ Asks for an administrator password every time |
| Dock icon graphs; CPU Usage, CPU History and GPU History windows | ✅ |
| App Nap, "Requires High Perf GPU", recently suspended | ❌ No public API |

How each feature is implemented on macOS, its limits and its verification status are in [docs/feature-parity.md](docs/feature-parity.md) (Chinese).

</details>

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/images/en/performance.png" alt="Performance page"><br><sub><b>Performance</b>: device tiles with live sparklines, then charts and details</sub></td>
    <td width="50%"><img src="docs/images/en/memory.png" alt="Memory lens on the Processes page"><br><sub><b>Memory lens</b>: compressed memory and Mach ports per process, memory pressure below</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/en/recent-apps.png" alt="Applications in last 12 hours"><br><sub><b>Last 12 hours</b>: running apps, plus apps that quit while Runvitra was recording</sub></td>
    <td width="50%"><img src="docs/images/en/inspector.png" alt="Process inspector"><br><sub><b>Inspector</b>: on the right of the Processes page, with Overview, Memory, Statistics, and Files & Ports</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/en/ports.png" alt="Searching by port"><br><sub><b>Ports</b>: type <code>:3000</code> to find the process listening on it</sub></td>
    <td width="50%"><img src="docs/images/en/menubar.png" alt="Menu bar panel"><br><sub><b>Menu bar</b>: a live overview and the top processes</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/en/settings.png" alt="Appearance settings"><br><sub><b>Settings</b>: follow the system or fix light / dark, and pick an accent colour</sub></td>
    <td width="50%"><img src="docs/images/en/about.png" alt="About page"><br><sub><b>About</b>: version, <i>Check for Updates</i>, repository, issues and licence</sub></td>
  </tr>
</table>

## Honest numbers

macOS only lets an ordinary app read resource usage for its own processes. Runvitra doesn't elevate itself; for other users' processes it shows CPU, memory, threads, compressed memory and port counts through the system's `top` (which macOS allows to read every process). What neither can read is labelled as such. The process table uses a symbol (hover it for the reason); the inspector and other pages spell it out:

| Shown | Meaning |
| --- | --- |
| `12.5%`, `0 B/s` | Measured. 0 really is 0 |
| `…` | Waiting for the first sample: rates need two samples |
| 🔒 | No permission: the process belongs to another user (such as root or `_windowserver`) and no system tool reports this value (for example disk I/O) |
| `—` | Not supported: this Mac has no reliable public source for it |

## Install

1. Download `Runvitra.zip` from the [latest release](https://github.com/hjxwz123/Runvitra/releases/latest) and check it against the SHA-256 in the release notes. For untagged commits, take the `Runvitra-app` artifact from the matching [CI run](https://github.com/hjxwz123/Runvitra/actions).
2. Unzip it and drag **Runvitra.app** to *Applications*.
3. The app is ad-hoc signed and not notarized, so the first launch is blocked. Open *System Settings › Privacy & Security* and click **Open Anyway**.

Runvitra can't run in the App Sandbox: the sandbox blocks reading other processes and running `launchctl`.

## Build from source

Requires macOS 14 or later and Xcode 15 or later (Swift 5.9+).

```bash
swift test                          # unit and integration tests
./scripts/build-app.sh              # builds build/Runvitra.app (universal)
ARCHS=arm64 ./scripts/build-app.sh  # Apple silicon only, faster
open build/Runvitra.app
```

You can also open `Package.swift` in Xcode and run the `Runvitra` target. Optional environment variables: `VERSION`, `BUILD_NUMBER`, `BUNDLE_ID`, `CODESIGN_IDENTITY`. After signing with a Developer ID, run `xcrun notarytool submit` to notarize.

**On Linux** you can build and test the platform-independent core on its own, so logic changes don't need a Mac:

```bash
swift test   # RunvitraCore only: CPU deltas, grouping, search and sort, ports, history, CSV, versions…
```

## Keyboard shortcuts

| Keys | Action |
| --- | --- |
| <kbd>⌘1</kbd> … <kbd>⌘7</kbd> | Switch pages (⌘7 About) |
| <kbd>⌘,</kbd> | Settings |
| <kbd>⌘F</kbd> | Search |
| <kbd>⌘N</kbd> | Run new task |
| <kbd>⌘E</kbd> / <kbd>⌥⌘E</kbd> | Quit / Force Quit the selected process (with confirmation) |
| <kbd>⌘I</kbd> | Show or hide the inspector |
| <kbd>⌘W</kbd> | Close the window; Runvitra stays in the menu bar |
| <kbd>⌘Q</kbd> | Quit Runvitra |
| <kbd>⌘R</kbd> | Refresh now (also while updates are paused) |
| <kbd>⇧⌘S</kbd> | Export the current snapshot as CSV |
| <kbd>⌥⌘T</kbd> | Keep the window on top |
| <kbd>⌥⌘1</kbd> / <kbd>⌥⌘2</kbd> / <kbd>⌥⌘3</kbd> | CPU Usage / CPU History / GPU History floating windows |

## Fan control

- **Performance › Fans**: Automatic and Max submit immediately. Fixed reveals a slider. Release it to submit, or use the arrow keys; rapid edits are combined. No Apply button is needed. This does not bypass authorization. Fixed and full speed are one-shot settings, not temperature control. Return them to automatic when finished.
- **Manage Presets › New Preset**: choose automatic, fixed or curve per fan. Linking uses each fan’s own speed range: 50% means halfway between minimum and maximum. Drag points or use the steppers; the last point is always full speed. Saving a preset does not activate it.
- **Fan Mode** in the app and menu bar offers your presets, Balanced Curve, Cooling Curve, full speed and a return to system control. Curves require the current passwordless helper in Settings › General. Closing the main window while Runvitra stays in the menu bar keeps control active. Sleep, quit, loss of contact or invalid temperatures trigger an attempt to restore and verify automatic control. Curves do not resume automatically on wake or relaunch.
- **Limitations**: curves use the hottest recognised live sensor, which can differ from the all-sensor temperature chart. The undocumented SMC interface varies by model. Recovery has only been simulated; it cannot be guaranteed if the helper itself crashes, is killed or the hardware refuses writes. If a handoff cannot be verified, immediately check fan speeds and restore automatic control. Do not run another fan controller at the same time.

## Permissions

| Feature | What it needs |
| --- | --- |
| Process list; system CPU, memory, disk, network, GPU | Nothing |
| CPU, memory, disk I/O, ports and open files of your own processes | Nothing |
| CPU, memory, threads, compressed memory and Mach ports of every process (`top`) | Nothing |
| Disk I/O, listening ports and open files of other users' processes | root. Runvitra doesn't elevate and shows *no permission* |
| Quitting, signalling or lowering the priority of your own processes | Nothing |
| Per-process network bytes and packets (`nettop`) | Nothing; nettop sees every user's processes |
| Spindump, System Diagnostics | Administrator password, asked by macOS each time |
| Fan speeds and temperatures | Nothing |
| Changing fan speed | Administrator password, asked by macOS each time; the bundled `runvitra-fan` exits as soon as it has written the value. With *Passwordless Fan Control* on: one authorization installs `runvitra-fan` as a root-owned setuid helper in `/Library/PrivilegedHelperTools`. It accepts only fan commands, works only for administrator accounts, and stays running only during a curve session. Stop the curve before removing it in Settings › General |
| Open Runvitra at login | Nothing; macOS may ask you to approve it in *Login Items & Extensions* |
| Reading the "Open at Login" list | *Automation › System Events*, asked only when you click the button |
| CPU / memory alerts | Notifications, asked only when you turn alerts on |
| Check for Updates | Network, only to `api.github.com`, only when you click *Check for Updates* or turn on automatic checks |

## Architecture

```mermaid
flowchart LR
    subgraph Core["RunvitraCore · builds on Linux"]
        direction TB
        M[Metrics engine<br/>CPU deltas · rates]
        Q[Grouping · search · sort]
        H[History · alerts · CSV · versions]
        S[Safety check<br/>PID + start time]
    end
    subgraph Mac["RunvitraMac · macOS system interfaces"]
        direction TB
        P[libproc · sysctl · Mach]
        I[IOKit · Metal · SystemConfiguration]
        T[top · nettop · launchctl · NSWorkspace]
    end
    SMC["RunvitraSMC · runvitra-fan<br/>fans and temperatures"]
    App["RunvitraApp<br/>SwiftUI · AppKit table · Canvas"]
    Mac --> Core
    App --> Core
    App --> Mac
    SMC --> Core
```

## Tests and CI

Every push runs [`.github/workflows/ci.yml`](.github/workflows/ci.yml):

1. **Linux**: the core unit tests in a `swift:6.1` container.
2. **macOS 26** (Xcode 26): all tests, including integration tests against the real system, then a universal `Runvitra.app`.
3. **Self-test**: the packaged app starts under `lldb` in `--ui-snapshot` mode and drives itself through more than 100 checks. They cover sampling, `top` and `nettop` data, every sort key, filters, ports, CSV, signals, priority, Quit and Force Quit, PID-reuse protection, running a task without a shell, startup items and launch at login, services, users, history and *Applications in last 12 hours*, Spindump and System Diagnostics, the fan helper and the passwordless helper's install, use and removal (with passwordless `sudo` on the CI machine), real clicks on the header buttons, closing the window and reopening it from the background, appearance switching, the English interface (no untranslated text), the Settings page, *Check for Updates*, the menu bar icon, floating windows and Dock icons. It also records Runvitra's own memory use in the foreground and background.
4. **Screenshots**: every page, lens, layout, inspector tab and settings category in light and dark, in Chinese and English, plus every page at the smallest window size, uploaded with `selftest.txt`. The CI virtual machine has no fans, so the fan page is screenshotted with mock values clearly labelled as preview data. Any failed check fails CI.
5. **Release**: pushing a `v*` tag builds that version and creates a GitHub Release with `Runvitra.zip`, its SHA-256 and the notes from `docs/releases/<tag>.md`.
6. **Website**: `site/` is published to GitHub Pages by `.github/workflows/pages.yml` whenever it changes on `main`.

## Privacy

Runvitra collects no analytics and uploads nothing about your Mac. Its only network request is *Check for Updates*: it asks `api.github.com` for this repository's latest stable release, sending only a generic `User-Agent: Runvitra`, and never downloads or installs anything by itself. Automatic checks are **off** by default. The system tools it runs (`top`, `nettop`, `launchctl`, `sample`, `AssetCacheManagerUtil`, and on request `spindump` and `sysdiagnose`) only read this Mac, and reports are saved where you choose. Launch at login is **off** by default. Staying in the menu bar and background recording are **on** by default. When App History is enabled and not paused, closing the window keeps the selected sampling rate. Both options can be turned off in Settings, and existing explicit preferences are preserved.

## Project layout

```
Sources/RunvitraCore       platform-independent logic (Linux and macOS)
Sources/RunvitraMac        libproc, Mach, IOKit, top, nettop, launchd, admin authorization, NSWorkspace
Sources/RunvitraSMC        C code that reads and writes the SMC (fans, temperatures)
Sources/RunvitraFanHelper  runvitra-fan: one-shot changes and supervised curve sessions
Sources/RunvitraApp        SwiftUI app, menu bar, floating windows, CI self-test
Tests/                     core unit tests and macOS integration tests
assets/logo               default icon preview (PNG) and classic icon sources (SVG); scripts/logo.py --png builds the iconset and variant previews
docs/feature-parity.md     feature-by-feature comparison with Task Manager and Activity Monitor
docs/releases              release notes, one file per tag
site/                      the website (static HTML, published to GitHub Pages)
```

## License

[AGPL-3.0](LICENSE)

Copyright © 2026 hjxwz123

## Acknowledgements

Thanks to the [LINUX DO](https://linux.do) community.
