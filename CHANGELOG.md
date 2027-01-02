# Changelog

All notable changes to Runvitra are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html). Each release also has full notes in [docs/releases](docs/releases).

## [Unreleased]

## [0.1.3] - 2027-01-02

### Added

- Fan presets with independent or linked settings, two built-in curves and a draggable temperature-to-speed editor.
- Fan mode switching, per-fan speeds and a shortcut to restore system control in the menu bar.
- Supervised curve sessions with temperature checks, heartbeats and verified attempts to return control to macOS on stop, sleep, quit or loss of contact. Curves require the updated passwordless helper. Hardware recovery has only been simulated.

### Changed

- Automatic and Max submit immediately. Fixed speed submits on slider release and combines rapid keyboard edits. Administrator authorization still applies.
- Multi-fan presets validate all targets before writing and attempt to restore automatic control if a group write fails.

## [0.1.2] - 2026-12-30

### Fixed

- Attribute verified system WebKit web content, graphics and networking processes to their host app in grouped Processes, App History and CSV exports. Unconfirmed services stay separate, and app-level process controls do not target the attributed services ([#4](https://github.com/hjxwz123/Runvitra/issues/4)).
- On the 16-inch M3 Max MacBook Pro (Mac15,9), use 30 live temperature keys instead of including latched peaks. Battery temperature is read separately ([#2](https://github.com/hjxwz123/Runvitra/issues/2)).
- Recognise SMC fan mode 3 as automatic, verify the handoff back to macOS and attempt to restore automatic control if a manual change fails. Thanks to [@Hankszhang](https://github.com/Hankszhang) for [#3](https://github.com/hjxwz123/Runvitra/pull/3).

## [0.1.1] - 2026-12-16

Second public release.

### Added

- A new default app icon (Aurora), with Pearl, Sunset and the original Classic icon also available. Settings › Appearance now also accepts a local PNG, JPEG, HEIC, TIFF, ICNS or WebP image as a custom icon, with replace and remove actions.
- Custom icons are decoded locally, validated, resized to 1024×1024 and saved as a copy under Application Support. The chosen icon applies in the app and the running Dock icon; live Dock graphs are preserved and Finder keeps the packaged default icon.

### Changed

- Cumulative energy is displayed in watt-hours (Wh), with precision that keeps small measured changes distinct. Underlying history, sorting, storage and CSV keep their joule values.
- Smoother sidebar page and resource-lens switching: detail pages use native NSTableView cells with fixed row heights, the sidebar avoids unrelated redraws, login-item status is read in the background, and process sorting and column layout are reused when switching lenses. Sampling rates and background history are unchanged.

### Fixed

- Startup-item Copy Path now copies the displayed plist path, and the Users sessions panel follows the visible filtered selection.
- Login-item status no longer briefly shows an unsupported state while loading, and corrupt or oversized custom images are rejected without replacing an existing icon.

## [0.1.0] - 2026-12-13

First public release.

### Added

- Processes page with seven lenses (Overview, CPU, Memory, Energy, Disk, Network, GPU), each with its own columns, default sort and summary graph; grouped, flat and tree layouts; more than 40 columns, including per-process GPU, network, disk, energy and listening ports; search by name, PID, path or `:port`; an inspector with Overview, Memory, Statistics, and Files & Ports tabs.
- Quit and Force Quit as separate actions, both re-checking the PID and start time first; Send Signal, Sample Process, and Spindump and System Diagnostics with an administrator password.
- Performance page with live tiles and graphs for CPU, memory, GPU, disks, network interfaces, the content cache and fans.
- Fan speeds and temperatures, with Automatic, fixed-speed and Maximum modes and optional passwordless fan control.
- App History recorded by the hour while Runvitra runs, with ranges, pause and clear, and the apps that ran in the last 12 hours.
- Login Items, Services (launchd, read-only) and Users pages.
- Menu bar icon in four styles with an overview panel, five live Dock icon graphs, and CPU Usage, CPU History and GPU History floating windows.
- Battery icon coloured by charge, with maximum capacity, cycle count and temperature.
- Alerts for sustained high CPU or memory, CSV export (42 columns), Run New Task without a shell, launch at login, staying in the menu bar, keep window on top.
- English and Simplified Chinese, light and dark appearance, nine accent colours, and Check for Updates against GitHub Releases.

[Unreleased]: https://github.com/hjxwz123/Runvitra/compare/v0.1.3...HEAD
[0.1.3]: https://github.com/hjxwz123/Runvitra/releases/tag/v0.1.3
[0.1.2]: https://github.com/hjxwz123/Runvitra/releases/tag/v0.1.2
[0.1.1]: https://github.com/hjxwz123/Runvitra/releases/tag/v0.1.1
[0.1.0]: https://github.com/hjxwz123/Runvitra/releases/tag/v0.1.0
