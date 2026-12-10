# Plasma Windows | Windows 11 Performance Fork

**Original Plasma. Native Windows. Performance without sacrificing customization.**

An independent fork of [ChPu437/plasma-windows](https://github.com/ChPu437/plasma-windows), bringing KDE Plasma to Windows 11 x64. The Windows kernel, Win32, DWM and native graphics stack remain intact. No WSL, Wine or replacement compositor.

## Mission

- Preserve original Plasma appearance, package IDs, QML APIs, configuration formats, themes and widgets.
- Support community Plasma 6 customizations (rices), reporting platform-specific limitations.
- Reduce measured CPU/GPU usage, memory, startup I/O and impact on games without silently removing features.
- Support multiple monitors, independent panels, mixed DPI, hotplug and refresh rates.
- Keep Windows applications and security mechanisms intact; provide safe, reversible shell switching.
- Compare Dolphin with Explorer before recommending it.

## Status: experimental source code

The parent reports a working Plasma 6.7.4 prototype on Windows 10 LTSC with desktop, panel, launcher, Windows task integration, tray, D-Bus and Dolphin. These are inherited milestones, not independently verified Windows 11 results.

This fork adds a CPU/memory sampler, opt-in Qt GPU rendering, startup/package fixes, stricter build preflight and monitor diagnostics. No Windows 11 build, installer, measured performance gain or stable shell replacement has been validated. Do not install as the main shell on a personal PC.

## Start here

- [One-command setup for D: (experimental full build)](docs/one-command-setup.md)

- [Build, preview, benchmarking and recovery](docs/windows11-build-and-test.md)
- [Performance and customization charter](docs/windows11-performance.md)
- [Multi-monitor engineering](docs/windows11-displays.md)
- [Canonical port patches](patches/PATCHES.md)
- [Inherited architecture](docs/architecture.md)
- [Inherited feature parity notes](docs/explorer-parity.md)

A source ZIP is not an installer. The experimental one-command build reconstructs Craft recipes against a historical blueprint revision. Full Windows build and runtime validation remain pending.

## Roadmap

| Milestone | Status |
| --- | --- |
| Fork, static audit, benchmark instrumentation | Started |
| Reproducible Windows 11 build | Experimental recipes added; compilation pending |
| Hardware rendering preview | Experimental |
| Multiple displays and mixed DPI | Diagnostic added; native fix pending |
| Plasma community customization | Unvalidated |
| Safe shell replacement in test VM | Unvalidated |
| Binary release and performance report | Pending |

## Credits and licensing

Original Windows port by [ChPu437](https://github.com/ChPu437/plasma-windows); Plasma and KDE Frameworks by the [KDE community](https://kde.org/). This independent fork preserves history, original copyright notices and the root [LICENSE](LICENSE) (GPL version 2 text). Qt/KDE dependencies retain their respective licenses; audit notices and corresponding-source obligations before binary redistribution. The new project direction is not a claim of authorship of the parent port, nor affiliation with KDE or Microsoft.

[Historical upstream README](docs/upstream-readme.md) preserves original milestones and instructions. Contributions should be small, measured and reproducible.
