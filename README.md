<div align="center">

<img src="assets/logo/icon.svg" width="132" height="132" alt="Runvitra app icon">

# Runvitra

**A native macOS task manager: the clear layout of the Windows 11 Task Manager,<br>everything Activity Monitor shows, and a quiet, Mac-native design.**

[![CI](https://github.com/hjxwz123/Runvitra/actions/workflows/ci.yml/badge.svg)](https://github.com/hjxwz123/Runvitra/actions/workflows/ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
![Swift 6.1](https://img.shields.io/badge/Swift-6.1-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-Swift%20Charts-0A84FF)
![Universal](https://img.shields.io/badge/Apple%20silicon%20%2B%20Intel-universal-5E5CE6)
![No root](https://img.shields.io/badge/root%20helper-none-34C759)

**English** · [简体中文](README.zh-CN.md)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
  <img src="docs/images/hero-light.png" alt="Runvitra showing the Processes page and the Performance page">
</picture>

## Why Runvitra

- **Familiar.** Seven pages and a "Run new task" dialog cover what the Windows 11 Task Manager does: Processes, Performance, App history, Startup items, Users, Details and Services. The look is Mac-native: a grouped sidebar, device tiles, quiet data bars and system colours in light and dark mode.
- **Complete.** A dedicated Activity Monitor page covers the CPU, Memory, Energy, Disk, Network, GPU and Cache tabs, including compressed memory, Mach ports and packets per process. It also has the View filters (with *Applications in last 12 hours*), the process hierarchy, the inspector, Sample Process, Spindump, System Diagnostics, Send Signal, Dock icon graphs and the floating CPU/GPU windows.
- **Honest.** Every number is either measured or labelled as *waiting for first sample*, *no permission* or *not supported*. Nothing that couldn't be read is ever shown as 0, and nothing is estimated. Values that come from a system tool such as `top` say so.
- **Safe by default.** Public APIs only: no private frameworks, no kernel extension, no resident root helper. Spindump and System Diagnostics ask for your administrator password through the standard macOS dialog each time you start one. Quitting and force-quitting are separate actions, and the PID and start time are checked again before any signal is sent.
- **Private.** Runvitra has no networking code. History stays in `~/Library/Application Support/Runvitra`.

> [!NOTE]
> The interface is currently in Simplified Chinese.

## Features

| Page | What you get |
| --- | --- |
| **Processes** | Apps, background processes and macOS processes, with helpers grouped under their app only when the bundle path proves it. An overview strip on top; columns for CPU, memory, disk, network, GPU and **listening ports**, with subtle in-cell data bars. Search, sort, a context menu, Quit and Force Quit. |
| **Performance** | A row of device tiles (CPU, memory, every disk, every network interface, GPU) with live sparklines; pick one for its chart and details. Rates and totals are kept apart, as are whole-system and per-process numbers. |
| **App history** | Per-app CPU time, disk, network and energy that Runvitra itself recorded. Choose a time range or clear it. A banner says when recording is paused. |
| **Startup items** | launchd login items and agents that can be identified reliably. Runvitra's own login item can be switched on in *Settings › General* (with an optional menu-bar-only start); everything else links to *System Settings › Login Items & Extensions*. |
| **Users** | Logged-in sessions next to accounts that only own background processes, with resources totalled per user. |
| **Details** | A PID-centric table with parent, start time, nice, architecture, path and **ports**. The inspector has four tabs: Overview, Memory, Statistics, and Files & Ports. |
| **Services** | launchd services and their state, per user and system-wide. Read-only. |
| **Activity Monitor** | Seven tabs with Activity Monitor's columns and bottom summary charts, View filters, hierarchy, Sample Process, Spindump, System Diagnostics, Send Signal and floating windows. |
| **Menu bar** | A tray icon with four styles (icon, CPU %, CPU + memory, CPU graph) and a panel showing live charts and the top processes. |

<details>
<summary><b>Activity Monitor parity: what's included and what macOS doesn't allow</b></summary>

| Activity Monitor | Runvitra |
| --- | --- |
| CPU tab: % CPU, CPU time, threads, idle wake-ups, GPU, kind, PID, user | ✅ |
| Memory tab: memory, compressed memory, Mach ports, purgeable, real, virtual and peak memory; pressure chart | ✅. Compressed memory, ports and purgeable come from the system's `top` |
| Energy tab: energy score, CPU power and energy, preventing sleep, sandbox | ✅. The score is `top`'s POWER value. Apple doesn't publish the *Energy Impact* formula, so Runvitra doesn't call it that |
| Disk and Network tabs: bytes, packets, rates, data/IO and packets charts | ✅. Per-process network comes from the system's `nettop` |
| GPU tab and GPU History window | ✅. Uses the driver's per-client GPU time |
| Cache tab | ✅. Read through `AssetCacheManagerUtil` |
| View menu: all, hierarchical, mine, system, other users, active, inactive, windowed, GPU, selected | ✅ |
| View menu: applications in last 12 hours | ✅ Recorded by Runvitra itself; apps that quit are listed with their last run time, and the view says how much of the 12 hours Runvitra was recording |
| Inspector, Sample Process, Send Signal, Quit and Force Quit | ✅ for your own processes |
| Spindump and System Diagnostics | ✅ Ask for the administrator password each time |
| Dock icon graphs; CPU Usage, CPU History and GPU History windows | ✅ |
| App Nap, *Requires high-performance GPU*, recent hangs | ❌ No public interface |

The full item-by-item record, with the macOS mechanism behind each feature, lives in [docs/feature-parity.md](docs/feature-parity.md).

</details>

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/images/performance.png" alt="Performance page"><br><sub><b>Performance:</b> device tiles with live sparklines, then the chart and details</sub></td>
    <td width="50%"><img src="docs/images/memory.png" alt="Activity Monitor memory tab"><br><sub><b>Memory tab:</b> compressed memory and Mach ports for every process</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/recent-apps.png" alt="Applications in last 12 hours"><br><sub><b>Last 12 hours:</b> running apps, plus apps that quit while Runvitra was recording</sub></td>
    <td width="50%"><img src="docs/images/inspector.png" alt="Process inspector"><br><sub><b>Inspector:</b> overview, memory, statistics, open files and ports</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/ports.png" alt="Searching by port"><br><sub><b>Ports:</b> type <code>:3000</code> to find whatever is listening on it</sub></td>
    <td width="50%"><img src="docs/images/menubar.png" alt="Menu bar panel"><br><sub><b>Menu bar:</b> live overview and top processes</sub></td>
  </tr>
</table>

## Honest numbers

macOS lets an unprivileged app read resource usage only for its own processes. Runvitra does not escalate privileges. For other users' processes it uses the system's own `top`, which macOS lets read every process: CPU, memory, threads, compressed memory and ports come from there, and the tooltip says so. What neither can read is labelled:

| Shown as | Meaning |
| --- | --- |
| `12.5%`, `0 B/s` | Measured. A zero is a real zero |
| 等待采样 *(waiting)* | Rates need two samples; the first one hasn't arrived yet |
| 无权限 *(no permission)* | The process belongs to another user, such as root or `_windowserver`, and no system tool reports this value (for example disk I/O) |
| 不支持 *(not supported)* | macOS has no reliable public source for this on this Mac |

## Install

1. Get `Runvitra.zip` from [Releases](https://github.com/hjxwz123/Runvitra/releases). Untagged commits are available as the `Runvitra-app` artifact of their [CI run](https://github.com/hjxwz123/Runvitra/actions).
2. Unzip it and drag **Runvitra.app** to *Applications*.
3. The build is ad-hoc signed and not notarized, so the first launch is blocked. Open *System Settings › Privacy & Security* and click **Open Anyway**.

Runvitra can't run in the App Sandbox, because the sandbox blocks reading other processes and running `launchctl`.

## Build from source

You need Xcode 15 or later (Swift 5.9+) on macOS 14 or later.

```bash
swift test                          # unit + integration tests
./scripts/build-app.sh              # build/Runvitra.app (universal)
ARCHS=arm64 ./scripts/build-app.sh  # Apple silicon only, faster
open build/Runvitra.app
```

You can also open `Package.swift` in Xcode and run the `Runvitra` target. Optional variables: `VERSION`, `BUILD_NUMBER`, `BUNDLE_ID` and `CODESIGN_IDENTITY` (Developer ID signing; then run `xcrun notarytool submit`).

**On Linux** the platform-independent core builds and tests on its own, which makes it easy to work on the logic without a Mac:

```bash
swift test   # RunvitraCore only: CPU deltas, grouping, search and sort, ports, history, CSV…
```

## Keyboard shortcuts

| Keys | Action |
| --- | --- |
| <kbd>⌘1</kbd> … <kbd>⌘8</kbd> | Switch page (⌘8 is Activity Monitor) |
| <kbd>⌘N</kbd> | Run new task |
| <kbd>⌘E</kbd> / <kbd>⌥⌘E</kbd> | Quit / Force Quit (with confirmation) |
| <kbd>⌘I</kbd> | Inspect the selected process |
| <kbd>⌘R</kbd> | Refresh now (also works while updates are paused) |
| <kbd>⇧⌘S</kbd> | Export the current snapshot as CSV |
| <kbd>⌥⌘T</kbd> | Keep the window on top |
| <kbd>⌥⌘1</kbd> / <kbd>⌥⌘2</kbd> / <kbd>⌥⌘3</kbd> | CPU Usage / CPU History / GPU History floating windows |

## Permissions

| Feature | What it needs |
| --- | --- |
| Process list; system-wide CPU, memory, disk, network and GPU | Nothing |
| CPU, memory, disk I/O, ports and open files of your own processes | Nothing |
| CPU, memory, threads, compressed memory and Mach ports of every process (`top`) | Nothing |
| Disk I/O, listening ports and open files of other users' processes | Root. Runvitra shows "no permission" instead |
| Quit, signal or deprioritize your own processes | Nothing |
| Per-process network bytes and packets (`nettop`) | Nothing. It sees every user's processes |
| Spindump and System Diagnostics | Your administrator password, asked by macOS each time |
| Open Runvitra at login | Nothing, but macOS may ask you to approve it in *Login Items & Extensions* |
| Reading "Open at Login" items | *Automation › System Events*, asked only after you click the button |
| CPU / memory alerts | Notification permission, asked when you turn alerts on |

## Architecture

```mermaid
flowchart LR
    subgraph Core["RunvitraCore · builds on Linux"]
        direction TB
        M[Metrics engine<br/>CPU deltas · rates]
        Q[Grouping · search · sort]
        H[History · alerts · CSV]
        S[Safety checks<br/>PID + start time]
    end
    subgraph Mac["RunvitraMac · macOS APIs"]
        direction TB
        P[libproc · sysctl · Mach]
        I[IOKit · Metal · SystemConfiguration]
        T[top · nettop · launchctl · NSWorkspace]
    end
    App["RunvitraApp<br/>SwiftUI · Swift Charts"]
    Mac --> Core
    App --> Core
    App --> Mac
```

## Testing and CI

Every push runs [`.github/workflows/ci.yml`](.github/workflows/ci.yml):

1. **Linux:** the core unit tests run in a `swift:6.1` container.
2. **macOS 15:** all tests run, including integration tests against the real system. Then a universal `Runvitra.app` is built.
3. **Self-test:** the packaged app is launched under `lldb` in `--ui-snapshot` mode and drives itself through 80+ checks. These cover sampling, `top` and `nettop` data, every sort key, filters, ports, CSV, signals, priority, quit vs. force quit, PID-reuse protection, shell-free task launch, startup items and the login item, services, users, history and *Applications in last 12 hours*, Spindump and System Diagnostics (with passwordless `sudo` on the CI machine), the menu bar icon, floating windows, the Dock icon and settings.
4. **Screenshots:** every page, tab and inspector panel is captured in light and dark mode, and the shots are uploaded with `selftest.txt`. Any failed check fails the build.
5. **Release:** pushing a `v*` tag publishes a GitHub Release with the zipped app.

## Privacy

Runvitra makes no network requests and collects no analytics. The system tools it runs (`top`, `nettop`, `launchctl`, `sample`, `AssetCacheManagerUtil`, and on request `spindump` and `sysdiagnose`) only read local information, and their reports are saved only where you choose. Opening at login, running in the menu bar after the window closes and background history recording are all **off** by default.

## Project layout

```
Sources/RunvitraCore   platform-independent logic (Linux + macOS)
Sources/RunvitraMac    libproc, Mach, IOKit, top, nettop, launchd, admin prompt, NSWorkspace
Sources/RunvitraApp    SwiftUI app, menu bar, floating windows, CI self-test
Tests/                  core unit tests and macOS integration tests
assets/logo             icon sources (SVG); scripts/logo.py renders the iconset
docs/feature-parity.md  Windows 11 and Activity Monitor feature record
```
