# AGENTS.md

本仓库是 **Phon** —— macOS 原生声学 YouTube Music 桌面客户端（Swift 6 / SwiftUI / AppKit / WKWebView / CoreAudio Process Tap），基于 GNU GPL-3.0-or-later 开源，使用纯 Swift Package（`Package.swift`）和 Command Line Tools 构建，无需 Xcode 工程。

## 重要工作约定

1. **禁止自动安装新版本**：**除非用户明确要求安装**（例如明确说“安装一下”“正式安装”“覆盖安装到 `/Applications`”），否则在完成代码修改、测试或本地构建后，**不得自动将构建产物覆盖安装到 `/Applications/Phon.app` 或 `~/Applications`**。
2. **禁止未经确认替换非本项目的同名应用**：安装到 `/Applications/Phon.app` 前，如发现目标应用的 `CFBundleIdentifier` 不是 `io.github.chenlcme.phon`，必须先向用户确认。
3. **不主动提交或推送 Git**：除非用户明确要求，否则不要自行执行 `git commit` 或 `git push`。

## 项目结构

- `Sources/PhonCore/`：与 UI/AppKit 解耦的纯 Swift 核心库，所有可测试逻辑（音频 DSP、Biquad 数学、AutoEq 解析、曲风分类与 25 套风格预设、代理/导航策略、LLM 客户端、AI 播放队列）应优先放在此处。
  - `Audio/`：`AudioModels.swift`、`NativeAudioDSP.swift`、`BiquadMath.swift`、`AudioSpectralAnalyzer.swift`、`AutoEQParser.swift`、`HeadphoneLibrary.swift`、`TrackGenreClassifier.swift`
  - `Web/`：`NavigationPolicy.swift`、`WebLoadDiagnostics.swift`
  - `Network/`：`ProxyModels.swift`
  - `AI/`：`LLMConfig.swift`、`LLMModels.swift`、`LLMClient.swift`、`ChatPlaybackQueue.swift`
- `Sources/Phon/`：macOS 宿主应用。
  - `App/`：`main.swift`（含 `--verify-resources` 校验入口）、`AppDelegate.swift`、`MainMenuBuilder.swift`
  - `Audio/`：`CoreAudioProcessTapEngine.swift`、`ProcessTapRenderKernel.swift`、`ProcessTapAnalysis.swift`、`AudioEngineStore.swift`、`AudioOutputDeviceMonitor.swift`、`TrackGenreResolver.swift`
  - `Web/`：`MusicWebViewController.swift`、`JSBridgeCoordinator.swift`、`AuthPopupWindowController.swift`
  - `UI/`：`About/`、`AudioStudio/`、`AIPlaylist/`、`Settings/`、`Web/`
  - `Support/`：`AppIdentity.swift`、`L10n.swift`（含 `AppResources` 加载与启动/打包资源自检）
  - `Resources/`：
    - `Scripts/`：`media-session.js`（`atDocumentStart`，隐藏 15s 快进快退并保持上一首/下一首）、`playback-prebuffer.js`（起播 10s 预缓冲）、`bridge-core.js`、`audio-engine.js`、`playlist-api.js`
    - `Audio/`：`headphone_profiles.json`（内置 AutoEq 耳机校准库）、`AutoEq-LICENSE.txt`
    - `Localization/`：`en.lproj/Localizable.strings`、`zh-Hans.lproj/Localizable.strings`
- `Tests/PhonTests/`：基于 Swift Testing 的单元测试套件。
- `scripts/`：`bundle.sh`（构建签名并校验 `dist/Phon.app`，支持 `--universal` 与 Developer ID）、`dmg.sh`（构建 `dist/Phon.dmg`）、`generate_icon.swift`、`DirectDistribution.entitlements`。
- `VERSION`：应用语义化版本号单一数据源。
- `docs/`：`TECHNICAL_DESIGN.md`（架构与模块设计）、`OPEN_SOURCE_AND_DISTRIBUTION_PLAN.md`（开源与独立直发方案）。

## 常用构建与验证命令

在命令行或沙盒环境下构建和测试时，使用仓库内缓存路径（与 `Makefile` 保持一致）：

```bash
# 编译 Debug
make build

# 运行全部单元测试
make test

# 校验注入 JS 脚本语法
make verify-scripts

# 构建、签名并校验 dist/Phon.app（不会安装到 /Applications）
make app

# 构建双架构通用版（arm64 + x86_64）dist/Phon.app 与 dist/Phon.dmg
make dmg-universal
```

直接调用 `swift test` / `swift build` 时请携带缓存参数：

```bash
CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache" \
  swift test --disable-sandbox --cache-path "$PWD/.build/swiftpm-cache"
```

仅当用户**明确要求安装**时，先运行 `./scripts/bundle.sh`，再使用 `ditto` 安装并校验签名与资源：

```bash
rm -rf "/Applications/Phon.app" && \
  /usr/bin/ditto "dist/Phon.app" "/Applications/Phon.app" && \
  /usr/bin/codesign --verify --deep --strict "/Applications/Phon.app" && \
  "/Applications/Phon.app/Contents/MacOS/Phon" \
    --verify-resources "/Applications/Phon.app/Contents/Resources/Phon_Phon.bundle"
```

## 编码与架构约束

- **Swift 6 严格并发**：UI 与状态 Store 保持 `@MainActor`；CoreAudio `RenderKernel.ioProc` 回调为实时音频线程，严禁在其中进行内存分配、ObjC/Swift 引用计数操作或阻塞锁。
- **双语本地化必同步**：增删 `L10n.Key` 时，必须同步更新 `en.lproj/Localizable.strings` 与 `zh-Hans.lproj/Localizable.strings`；`AppResources.verify` 会在构建时校验全部 key。
- **系统「播放中（Now Playing）」协同**：不要在宿主 Swift 侧写入 `MPNowPlayingInfoCenter`（会与 WebKit 内置 MediaRemote 客户端冲突）；媒体控制行为统一在 `Resources/Scripts/media-session.js` 中通过 `navigator.mediaSession` 处理。
- **JS 脚本变更校验**：修改 `Resources/Scripts/*.js` 后，建议用 `make verify-scripts`（系统自带 `jsc`）验证语法与核心逻辑；若新增脚本文件，需同步更新 `AppResources.verify` 与 `main.swift`。
- **智能音效与曲风预设**：智能音效采用「每首歌锁定单一预设」策略（iTunes Search API + 本地持久化缓存 + 兜底一次性判定），不引入播放中途漂移或额外强度倍率开关。
- **测试要求**：任何核心逻辑改动后都应运行 `make test` 确保全部测试通过；新增核心能力需在 `Tests/PhonTests/` 补充对应单元测试。
