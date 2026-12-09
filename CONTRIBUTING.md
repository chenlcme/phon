# Contributing to Phon

Thanks for your interest in contributing to **Phon**!

## Development Setup

- macOS 14.0+ (14.2+ recommended to exercise CoreAudio Process Tap DSP)
- Swift 6 Command Line Tools (`swift --version`)

```bash
# Build debug binary
make build

# Run all unit tests
make test

# Validate injected JS scripts with JavaScriptCore
make verify-scripts

# Build dist/Phon.app (does not touch /Applications)
make app
```

## Guidelines

- **Pure testable core**: Keep DSP math, AutoEq parsing, genre classification, navigation policies, proxy models, and LLM clients in `Sources/PhonCore/` with Swift Testing unit tests in `Tests/PhonTests/`.
- **Swift 6 concurrency**: Keep UI and stores `@MainActor`. Never allocate, lock, or perform ObjC/Swift retain/release inside the real-time CoreAudio `RenderKernel.ioProc` audio thread.
- **Bilingual strings**: Keep `Sources/Phon/Resources/Localization/en.lproj/Localizable.strings` and `zh-Hans.lproj/Localizable.strings` in sync with `L10n.Key`. `Phon --verify-resources` validates all keys automatically.
- **Non-affiliation**: Do not add official YouTube / Google trademarks or logos to app icons or branding.

## License

By contributing, you agree that your contributions will be licensed under the **GNU General Public License v3.0 or later (GPL-3.0-or-later)**.
