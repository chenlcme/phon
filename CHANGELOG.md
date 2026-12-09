# Changelog

All notable changes to **Phon** will be documented in this file.

## [Unreleased]

### Changed
- Rebranded project, SwiftPM package, app bundle, and identifiers to **Phon** (`io.github.chenlcme.phon`) under **GPL-3.0-or-later**.
- Designed and integrated the original **Phon Monogram** macOS app icon in `scripts/generate_icon.swift`.
- Removed unstable near-end connection warm-up and genre prefetching while preserving start-of-track prebuffering.
- Added custom Obsidian dark **About Phon** window with version info, disclaimer, bundled open-source license viewer, and optional voluntary sponsorship link hooks.
- Added external `VERSION` file, Universal Binary (`arm64` + `x86_64`) packaging support, `DirectDistribution.entitlements`, and GitHub Actions CI/Release workflows.
