# Changelog

All notable changes to Runvitra are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html). Each release also has full notes in [docs/releases](docs/releases).

## [Unreleased]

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

[Unreleased]: https://github.com/hjxwz123/Runvitra/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/hjxwz123/Runvitra/releases/tag/v0.1.0
