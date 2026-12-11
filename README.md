<div align="center">

<img src="assets/logo/icon.svg" width="132" height="132" alt="TaskScope app icon">

# TaskScope

**A native macOS task manager with the layout of the Windows 11 Task Manager<br>and everything Activity Monitor can show you.**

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
  <img src="docs/images/hero-light.png" alt="TaskScope showing the Activity Monitor CPU tab and the Performance page">
</picture>

## Why TaskScope

- **Familiar.** Seven pages and a "Run new task" dialog follow the Windows 11 Task Manager: Processes, Performance, App history, Startup apps, Users, Details and Services.
- **Complete.** A dedicated Activity Monitor page covers the CPU, Memory, Energy, Disk, Network, GPU and Cache tabs. It also has the View filters, the process hierarchy, the inspector, Sample Process, Send Signal, Dock icon graphs and the floating CPU/GPU windows.
- **Honest.** Every number is either measured or labelled as *waiting for first sample*, *no permission* or *not supported*. Nothing that couldn't be read is ever shown as 0, and nothing is estimated.
- **Safe by default.** Public APIs only: no private frameworks, no kernel extension, no root helper, no shell. Quitting and force-quitting are separate actions, and the PID and start time are checked again before any signal is sent.
- **Private.** TaskScope has no networking code. History stays in `~/Library/Application Support/TaskScope`.

> [!NOTE]
> The interface is currently in Simplified Chinese.

## Features

| Page | What you get |
| --- | --- |
| **Processes** | Apps, background processes and macOS processes, with helpers grouped under their app only when the bundle path proves it. Columns for CPU, memory, disk, network, GPU and **listening ports**. Search, sort, a context menu, Quit and Force Quit. |
| **Performance** | Live CPU (total and per core), memory and memory pressure, every disk, every network interface and the GPU. Rates and totals are kept apart, as are whole-system and per-process numbers. |
| **App history** | Per-app CPU time, disk, network and energy that TaskScope itself recorded. Choose a time range or clear it. A banner says when recording is paused. |
| **Startup apps** | launchd login items and agents that can be identified reliably. You can switch TaskScope's own login item on or off; everything else links to *System Settings › Login Items & Extensions*. |
| **Users** | Logged-in sessions next to accounts that only own background processes, with resources totalled per user. |
| **Details** | A PID-centric table with parent, start time, nice, architecture, path and **ports**. The inspector has four tabs: Overview, Memory, Statistics, and Files & Ports. |
| **Services** | launchd services and their state, per user and system-wide. Read-only. |
| **Activity Monitor** | Seven tabs with Activity Monitor's columns and bottom summary charts, View filters, hierarchy, Sample Process, Send Signal and floating windows. |
| **Menu bar** | A tray icon with four styles (icon, CPU %, CPU + memory, CPU graph) and a panel showing live charts and the top processes. |

<details>
<summary><b>Activity Monitor parity: what's included and what macOS doesn't allow</b></summary>

| Activity Monitor | TaskScope |
| --- | --- |
| CPU tab: % CPU, CPU time, threads, idle wake-ups, GPU, kind, PID, user | ✅ |
| Memory tab: memory, real, virtual and peak memory; pressure chart | ✅ |
| Energy tab: CPU power and energy from the kernel, preventing sleep, sandbox | ✅. *Energy Impact* is a private formula, so it isn't faked |
| Disk and Network tabs: bytes, rates, data/IO and packets charts | ✅. Per-process network comes from the system's `nettop` |
| GPU tab and GPU History window | ✅. Uses the driver's per-client GPU time |
| Cache tab | ✅. Read through `AssetCacheManagerUtil` |
| View menu: all, hierarchical, mine, system, other users, active, inactive, windowed, GPU, selected | ✅ |
| Inspector, Sample Process, Send Signal, Quit and Force Quit | ✅ for your own processes |
| Dock icon graphs; CPU Usage, CPU History and GPU History windows | ✅ |
| Compressed memory per process, Mach ports per process, spindump, sysdiagnose | ❌ These need `task_for_pid` or root, which TaskScope will not request |

The full item-by-item record, with the macOS mechanism behind each feature, lives in [docs/feature-parity.md](docs/feature-parity.md).

</details>

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="docs/images/performance.png" alt="Performance page"><br><sub><b>Performance:</b> live CPU, memory, disk, network and GPU charts</sub></td>
    <td width="50%"><img src="docs/images/inspector.png" alt="Process inspector"><br><sub><b>Inspector:</b> overview, memory, statistics, open files and ports</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/ports.png" alt="Searching by port"><br><sub><b>Ports:</b> type <code>:3000</code> to find whatever is listening on it</sub></td>
    <td width="50%"><img src="docs/images/menubar.png" alt="Menu bar panel"><br><sub><b>Menu bar:</b> live overview and top processes</sub></td>
  </tr>
</table>

## Honest numbers

macOS lets an unprivileged app read resource usage only for its own processes. TaskScope does not escalate privileges, so it shows you exactly what it could and couldn't read:

| Shown as | Meaning |
| --- | --- |
| `12.5%`, `0 B/s` | Measured. A zero is a real zero |
| 等待采样 *(waiting)* | Rates need two samples; the first one hasn't arrived yet |
| 无权限 *(no permission)* | The process belongs to another user, such as root or `_windowserver` |
| 不支持 *(not supported)* | macOS has no reliable public source for this on this Mac |

## Install

1. Get `TaskScope.zip` from [Releases](https://github.com/hjxwz123/Runvitra/releases). Untagged commits are available as the `TaskScope-app` artifact of their [CI run](https://github.com/hjxwz123/Runvitra/actions).
2. Unzip it and drag **TaskScope.app** to *Applications*.
3. The build is ad-hoc signed and not notarized, so the first launch is blocked. Open *System Settings › Privacy & Security* and click **Open Anyway**.

TaskScope can't run in the App Sandbox, because the sandbox blocks reading other processes and running `launchctl`.

## Build from source

You need Xcode 15 or later (Swift 5.9+) on macOS 14 or later.

```bash
swift test                          # unit + integration tests
./scripts/build-app.sh              # build/TaskScope.app (universal)
ARCHS=arm64 ./scripts/build-app.sh  # Apple silicon only, faster
open build/TaskScope.app
```

You can also open `Package.swift` in Xcode and run the `TaskScope` target. Optional variables: `VERSION`, `BUILD_NUMBER`, `BUNDLE_ID` and `CODESIGN_IDENTITY` (Developer ID signing; then run `xcrun notarytool submit`).

**On Linux** the platform-independent core builds and tests on its own, which makes it easy to work on the logic without a Mac:

```bash
swift test   # TaskScopeCore only: CPU deltas, grouping, search and sort, ports, history, CSV…
```

## Keyboard shortcuts

| Keys | Action |
| --- | --- |
| <kbd>⌘1</kbd> … <kbd>⌘8</kbd> | Switch page (⌘8 is Activity Monitor) |
| <kbd>⌘N</kbd> | Run new task |
| <kbd>⌘E</kbd> / <kbd>⌥⌘E</kbd> | End task / Force quit (with confirmation) |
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
| The same for other users' processes | Root. TaskScope shows "no permission" instead |
| Quit, signal or deprioritize your own processes | Nothing |
| Per-process network (`nettop`) | Nothing. It sees every user's processes |
| Reading "Open at Login" items | *Automation › System Events*, asked only after you click the button |
| CPU / memory alerts | Notification permission, asked when you turn alerts on |

## Architecture

```mermaid
flowchart LR
    subgraph Core["TaskScopeCore · builds on Linux"]
        direction TB
        M[Metrics engine<br/>CPU deltas · rates]
        Q[Grouping · search · sort]
        H[History · alerts · CSV]
        S[Safety checks<br/>PID + start time]
    end
    subgraph Mac["TaskScopeMac · macOS APIs"]
        direction TB
        P[libproc · sysctl · Mach]
        I[IOKit · Metal · SystemConfiguration]
        T[nettop · launchctl · NSWorkspace]
    end
    App["TaskScopeApp<br/>SwiftUI · Swift Charts"]
    Mac --> Core
    App --> Core
    App --> Mac
```

## Testing and CI

Every push runs [`.github/workflows/ci.yml`](.github/workflows/ci.yml):

1. **Linux:** the core unit tests run in a `swift:6.1` container.
2. **macOS 15:** all tests run, including integration tests against the real system. Then a universal `TaskScope.app` is built.
3. **Self-test:** the packaged app is launched under `lldb` in `--ui-snapshot` mode and drives itself through 60+ checks. These cover sampling, every sort key, filters, ports, CSV, signals, priority, quit vs. force quit, PID-reuse protection, shell-free task launch, startup items, services, users, history, the menu bar icon, floating windows, the Dock icon and settings.
4. **Screenshots:** every page, tab and inspector panel is captured in light and dark mode, and the shots are uploaded with `selftest.txt`. Any failed check fails the build.
5. **Release:** pushing a `v*` tag publishes a GitHub Release with the zipped app.

## Privacy

TaskScope makes no network requests and collects no analytics. The system tools it runs (`nettop`, `launchctl`, `sample`, `AssetCacheManagerUtil`) only read local information. Running in the menu bar after the window closes and background history recording are both **off** by default.

## Project layout

```
Sources/TaskScopeCore   platform-independent logic (Linux + macOS)
Sources/TaskScopeMac    libproc, Mach, IOKit, nettop, launchd, NSWorkspace
Sources/TaskScopeApp    SwiftUI app, menu bar, floating windows, CI self-test
Tests/                  core unit tests and macOS integration tests
assets/logo             icon sources (SVG); scripts/logo.py renders the iconset
docs/feature-parity.md  Windows 11 and Activity Monitor feature record
```
