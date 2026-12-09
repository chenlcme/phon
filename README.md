# Phon

**A native, lightweight macOS acoustic desktop client for YouTube Music.**

English | [简体中文](README.zh-CN.md)

> **Disclaimer**: Phon is an independent, unofficial open-source project and is not affiliated with, endorsed by, or connected to Google LLC or YouTube.

---

## Highlights

- **Pure Native macOS Experience (No Electron)**
  - Built with Swift 6, SwiftUI, AppKit, and `WKWebView` using an obsidian `#030303` seamless titlebar.
  - Background playback via Dock (closing the main window hides it without interrupting audio), App Nap prevention, Dock right-click controls, and native Control Center **Now Playing** / media key / AirPods integration.
- **Dual-Layer Native Audio Studio (CoreAudio Process Tap DSP)**
  - **Layer 1 · Headphone Acoustic Calibration**: Parametric EQ (`PK` / `LSC` / `HSC` + anti-clipping Preamp) with 18+ built-in AutoEq profiles (Bose QC45/Ultra, AirPods Pro/Max, Sony XM4/XM5, Sennheiser HD 600/650, etc.), custom Equalizer APO `.txt` import, and automatic per-output-device profile switching via CoreAudio.
  - **Layer 2 · Smart Sound & Style EQ**: 25 genre-tuned presets with per-track preset locking, 10-band graphic EQ, stereo width control, dynamic loudness leveling, soft safety limiter, real-time frequency response chart, and live FFT spectrum.
  - **Thoughtful Playback Guards**: Automatic pause when headphones disconnect to built-in speakers, plus a sleep timer with smooth 15-second fade-out.
- **Conversational AI Playlist Assistant (`⌘K`)**
  - Bring your own API key (OpenAI Responses API or Claude-compatible endpoints, including local Ollama / LM Studio).
  - Search YouTube Music directly, audition tracks in the main player with full Audio Studio DSP, add tracks in one click, and review bulk playlist edits with visual Diff confirmation cards before anything is written.
- **Built-in Network Proxy & Recovery**
  - Follows macOS system proxy / TUN by default, or routes traffic through a per-app HTTP / SOCKS5 proxy (`WKWebsiteDataStore.proxyConfigurations`) with automatic reconnect after sleep/network switches.

---

## Requirements

- **macOS 14.0+** (Sonoma / Sequoia or later; **macOS 14.2+** recommended for native CoreAudio Process Tap Audio Studio)
- Apple Silicon (`arm64`) or Intel (`x86_64`)

---

## Installation

### Download from GitHub Releases

1. Download the latest `Phon-*.dmg` from [Releases](https://github.com/chenlcme/phon/releases).
2. Drag **Phon.app** into `/Applications`.
3. If the release build is unsigned (ad-hoc signed), clear the macOS quarantine attribute once before opening:
   ```bash
   xattr -dr com.apple.quarantine "/Applications/Phon.app"
   ```

### Audio Studio Permission

On macOS 14.2+, Phon uses Apple's native **CoreAudio Process Tap** to process only its own playback audio. When you enable Audio Studio for the first time, grant **Screen & System Audio Recording** permission in **System Settings → Privacy & Security** so the native DSP engine can attach.

---

## Building from Source

Requires macOS with Swift 6 Command Line Tools (no Xcode project needed):

```bash
# Build debug binary
make build

# Run unit tests
make test

# Build dist/Phon.app (current architecture)
make app

# Build Universal dist/Phon.app (arm64 + x86_64) and dist/Phon.dmg
make dmg-universal
```

---

## Privacy

Phon collects **zero telemetry or analytics**. Credentials (proxy passwords and AI API keys) stay in your local macOS Keychain. See [PRIVACY.md](PRIVACY.md) for full details.

---

## Support Phon

Phon is completely free and open source — no feature locks, no paywalls, and no ads. If Phon makes listening on your Mac noticeably better, you can optionally support ongoing maintenance by buying the author a coffee (links can be configured via `.github/FUNDING.yml` and `AppIdentity`).

---

## License

Phon is licensed under the **GNU General Public License v3.0 or later (GPL-3.0-or-later)**. See [LICENSE](LICENSE) for details.

Third-party notices (including AutoEq headphone calibration data under the MIT License) are documented in [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
