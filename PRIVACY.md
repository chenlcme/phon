# Privacy Policy / 隐私说明

Phon is designed as a **local-first, zero-telemetry** macOS application.

## What Phon Does NOT Collect

- No analytics, crash trackers, usage telemetry, or advertising SDKs.
- No Phon-operated backend servers receive your listening history, cookies, playlists, or account details.

## Direct Network Connections Made by Phon

1. **YouTube Music & Google Sign-In (`music.youtube.com`, `accounts.google.com`, etc.)**
   - Handled directly by macOS `WKWebView` using the standard local `WKWebsiteDataStore`. Phon does not extract or transmit your Google password or session cookies to any third party.
2. **Smart Sound Genre Lookup (`itunes.apple.com/search`)**
   - Only when **Smart Sound** mode is active and a track is not already in the local cache (`~/Library/Application Support/Phon/track_genres_cache.json`), Phon queries Apple's public iTunes Search API with the track's title and artist to look up its genre.
3. **AI Playlist Assistant (User-Configured Endpoint Only)**
   - Inactive unless you explicitly configure a model endpoint and send a chat message. Requests are sent solely to the Base URL you configured (cloud provider or local Ollama/LM Studio).

## Local Storage & Permissions

- **macOS Keychain**: Stores your optional proxy password and AI API key locally under `io.github.chenlcme.phon`.
- **Application Support (`~/Library/Application Support/Phon/`)**: Stores imported AutoEq profiles (`headphone_profiles_custom.json`) and cached track genre lookups (`track_genres_cache.json`).
- **System Audio Recording Permission (macOS 14.2+)**: Used strictly with CoreAudio Process Tap to process Phon's own playback audio in real time in memory. Audio is never recorded to disk or sent over the network.

---

### 中文摘要

- **零遥测**：Phon 不收集任何使用统计、行为埋点或个人数据，也没有开发者后台服务器接收你的账号或歌单信息。
- **本机存储**：Google 登录态保存在系统 `WKWebsiteDataStore`；代理密码与 AI API 密钥仅保存在本机 macOS 钥匙串；自定义耳机配置与曲风缓存保存在 `~/Library/Application Support/Phon/`。
- **网络请求范围**：除直接访问 YouTube Music / Google 登录外，仅在开启「智能音效」且本地未命中缓存时向 Apple 公开的 iTunes Search API 查询曲目流派，以及在你主动使用「AI 歌单助手」时请求你自己配置的模型地址。
- **系统音频录制权限**：仅用于 CoreAudio Process Tap 在内存中实时处理 Phon 自身播放的音频，绝不录音落盘，也不上传网络。
