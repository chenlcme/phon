# MacYouTubeMusic 技术设计文档（Technical Design Document）

> **版本**：v1.3  
> **状态**：设计评审中  
> **目标平台**：macOS 14.0+ (Sonoma / Sequoia / Tahoe)  
> **应用显示名称**：`YouTube Music`（工程包名：`MacYouTubeMusic`，Bundle ID：`com.chenlcme.mac-youtube-music`）  
> **技术栈**：Swift 6 + SwiftUI + AppKit + WebKit (`WKWebView`) + CoreAudio + Web Audio API + Swift Package Manager

---

## 1. 背景与产品目标

### 1.1 产品定位
构建一款**个人主力自用优先、架构整洁可开源**的 macOS 专属 YouTube Music 桌面客户端。在保留官方网页完整曲库、推荐算法与稳定 Google 登录体验的前提下，提供纯粹的 macOS 原生外壳质感、系统级后台播放与媒体中心联动、独立代理配置，以及专业级双层音频/智能音效引擎。

### 1.2 核心目标（In-Scope）
1. **原生轻量与暗色融合窗口**：采用 Swift/SwiftUI + `WKWebView` 原生构建，无 Electron 内存与包体负担；透明标题栏无缝衔接 YouTube Music `#030303` 暗色顶栏，不魔改官方页面 DOM。
2. **纯 Dock 后台常驻与系统媒体联动**：关闭主窗口仅隐藏并在后台持续播放（防 App Nap 节流），不额外占用顶部菜单栏图标；完整联动 macOS 系统自带「播放中（Now Playing）」控制中心卡片、锁屏控制、键盘媒体键与 AirPods，提供 Dock 右键播放/点赞/复制链接快捷菜单，并在耳机断开切回外放时自动暂停防公放。
3. **双层专业音频、设备感知与智能音效引擎**：
   - **第一层 · 耳机声学校准（Headphone Calibration）**：基于 Parametric EQ（精准频点 + Q 值 + 防削波 Preamp），内置主流耳机 AutoEq 校准库（含 Bose QC45、AirPods 系列、Sony XM 系列、森海塞尔等），支持导入标准 AutoEq `.txt` 参数文件，并基于 CoreAudio **按当前输出设备自动记忆与切换对应校准**。
   - **第二层 · 智能音效 / 风格预设 / 自定义 EQ**：与耳机校准独立叠加，提供基于本地实时频谱与动态响度分析的**智能音效**、多种精选风格预设、10 段手动均衡器、声场宽度、播放/暂停 60ms 平滑微淡入淡出及睡眠定时平滑淡出。
4. **独立网络代理、恢复与保活能力**：默认跟随系统代理 / TUN，支持在偏好设置中为应用单独配置 HTTP / SOCKS5 代理（基于 macOS 14+ 原生 `WKWebsiteDataStore.proxyConfigurations`）；支持休眠唤醒/切代理后的断网自动恢复、启动恢复上次页面，以及轻量化「仍在收听吗？」防自动暂停保活。
5. **对话式 AI 歌单维护助手（Milestone 4，按需呼出）**：支持用户自行配置 **OpenAI 兼容** 或 **Claude（Anthropic）兼容** 协议（自定义 Base URL、API Key 与模型名，复用应用内代理）；采用多轮对话 + Tool Calling 形态，支持自然语言搜歌并在对话框内展示实库核验后的曲目列表，**直接点击即可在主播放器试听，满意一键加入指定歌单**；批量去重/清理/重排操作则在对话流内渲染可视化 Diff 确认卡。
6. **精致视觉细节、免 Xcode 构建与中英文双语**：音效面板支持从当前专辑封面提取低饱和度主色的**环境微光（Ambient Glow，可开关）**；纯 Swift Package (`Package.swift`) + 本地打包脚本，本机仅凭 Swift Command Line Tools 即可构建签名 `.app` 与 `.dmg`；原生 UI 自动随系统切换简中 / 英文。

### 1.3 明确非目标（Out-of-Scope）
- 不逆向 InnerTube 私有协议或剥离网页重建播放引擎（保证账号与播放长期稳定）。
- 不内置广告拦截器或 SponsorBlock 脚本。
- 不开发自定义菜单栏迷你控制图标、桌面悬浮歌词条或第三方音乐词库接入（直接使用官方网页自带歌词）。
- 不接入 Last.fm、Discord Rich Presence、AppleScript 等第三方生态联动。

---

## 2. 系统总体架构

### 2.1 分层架构图

```mermaid
flowchart TB
    subgraph NativeApp["macOS Native Host (Swift 6 / SwiftUI + AppKit)"]
        AppDel["AppDelegate<br/>生命周期 / Dock 菜单 / App Nap 守护"]
        MainWin["MainWindowController<br/>32pt 暗色融合顶栏 / 快捷键 / 窗口记忆"]
        AudioPop["AudioStudioPopover (SwiftUI)<br/>耳机校准 + 智能/风格 EQ + 实时频响曲线"]
        AIDrawer["AIPlaylistChatDrawer (SwiftUI)<br/>多轮对话 / 曲目卡片一键试听加单 / 内嵌 Diff 确认"]
        SettingsWin["SettingsWindowController (SwiftUI)<br/>通用偏好 / 网络代理 / AI 模型配置"]

        subgraph Stores["Domain State Stores (@Observable)"]
            PlayStore["PlaybackStateStore<br/>曲目元数据 / 点赞态 / 封面主色 / 睡眠定时"]
            AudioStore["AudioEngineStore<br/>双层配置 / AutoEq 库 / 设备映射表"]
            DeviceMon["AudioOutputDeviceMonitor<br/>CoreAudio 输出设备监听 / 断连防公放"]
            ProxyStore["ProxySettingsStore<br/>系统/HTTP/SOCKS5 代理 & 断网恢复"]
            AIStore["AIPlaylistAssistantStore<br/>OpenAI & Claude 协议客户端 / 歌单 Diff 编排"]
        end

        WebCtrl["MusicWebViewController<br/>WKWebView 托管 / UA / OAuth 弹窗 / 页面恢复"]
        Bridge["JSBridgeCoordinator<br/>WKScriptMessageHandler 双向通道"]
    end

    subgraph WebContent["WKWebView WebContent Process (music.youtube.com)"]
        YTM["YouTube Music Official Web App<br/>MSE <video> + navigator.mediaSession"]
        BridgeJS["bridge-core.js<br/>状态镜像 / 点赞与链接 / 防暂停保活"]
        PlaylistJS["playlist-api.js<br/>同源读取歌单 / 实库搜歌核验 / 确认后写入"]
        AudioJS["audio-engine.js<br/>双层 DSP + FFT 智能分析 + 淡入淡出/睡眠淡出"]
    end

    subgraph MacOS["macOS System Services"]
        MediaRemote["Control Center Now Playing<br/>媒体键 / AirPods / 锁屏卡片"]
        CoreAudio["CoreAudio HAL<br/>蓝牙/外放设备切换监听"]
        NWProxy["Network.framework<br/>ProxyConfiguration & NWPathMonitor"]
        Workspace["NSWorkspace<br/>外链浏览器 / 休眠唤醒通知"]
    end

    AppDel --> MainWin
    AppDel --> PlayStore
    MainWin --> WebCtrl
    MainWin --> AudioPop
    MainWin --> AIDrawer
    AppDel --> SettingsWin

    AudioPop <--> AudioStore
    AudioPop <--> PlayStore
    AIDrawer <--> AIStore
    SettingsWin <--> ProxyStore
    SettingsWin <--> AIStore
    DeviceMon --> AudioStore
    DeviceMon --> PlayStore
    CoreAudio --> DeviceMon
    AudioStore <--> Bridge
    PlayStore <--> Bridge
    AIStore <--> Bridge
    ProxyStore --> NWProxy --> WebCtrl

    WebCtrl <--> Bridge
    Bridge <--> BridgeJS
    Bridge <--> PlaylistJS
    Bridge <--> AudioJS
    WebCtrl --> Workspace

    BridgeJS <--> YTM
    PlaylistJS <--> YTM
    AudioJS <--> YTM
    YTM <-->|WebKit 原生 MediaSession 桥接| MediaRemote
```

### 2.2 线程与进程模型
- **UI & Store 均标注 `@MainActor`**：消除 Swift 6 严格并发模式下的数据竞争风险；文件读写、AutoEq 解析及代理连通性探测在独立 `Task.detached` / `URLSession` 异步执行。
- **WebContent 隔离进程**：`WKWebView` 的网页渲染与 Web Audio API DSP 运算运行在独立的 `WebContent` 进程中，不阻塞原生 SwiftUI 交互；音频分析仅在 Web 侧音频线程与轻量化定时循环完成，不向主进程频繁传输原始 PCM 数据。

---

## 3. 核心模块详细设计

### 3.1 无缝暗色窗口与原生交互（`MainWindowController`）

#### 窗口外观配置
为确保与 YouTube Music 原生 `#030303` 极夜深色界面融为一体，且完全不侵入修改网页 DOM：
- **Window Style Mask**：`[.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]`
- **Titlebar 属性**：
  - `titlebarAppearsTransparent = true`
  - `titleVisibility = .hidden`
  - `backgroundColor = NSColor(srgbRed: 3/255, green: 3/255, blue: 3/255, alpha: 1.0)`
  - `appearance = NSAppearance(named: .darkAqua)`（固定深色窗口外观，保证交通灯区域与暗色滚动条在系统浅色模式下同样协调）
  - `isMovableByWindowBackground = false`（仅顶部 28pt 标题栏区域允许拖拽，避免干扰网页内拖动进度条或歌单排序）
- **布局结构**：
  - **顶部原生顶栏（高度 `32pt`）**：背景 `#030303`，与下方 `WKWebView` 边缘做极微妙的 `0.5pt` 分割线或无缝过渡。
    - 左侧预留 `76pt` 给原生红/黄/绿交通灯按钮。
    - 中间为可拖拽窗口区域，播放时可轻柔显示当前曲目 `歌曲名 — 歌手`（透明度 `0.55`，悬停略微提亮，支持在设置中关闭）。
    - 最右侧放置**极简声波/均衡器胶囊按钮**（`AudioTriggerButton`）：平时为低调半透明单色图标；当任意音效层（耳机校准或智能/风格音效）启用时，图标旁亮起一颗微弱的状态光点（脉冲青色代表智能音效，柔和琥珀/暖红代表手动/耳机校准）。点击打开原生暗色 `NSPopover`。
  - **内容区**：`WKWebView` 紧贴顶部 32pt 栏下方铺满剩余区域，不做任何顶部 inset 覆盖，彻底规避 YouTube Music 顶栏改版导致的按钮遮挡问题。
- **窗口状态持久化**：
  - 默认尺寸 `1280 × 820`，最小尺寸 `900 × 620`。
  - 调用 `window.setFrameAutosaveName("MacYouTubeMusicMainWindow")` 自动记忆上次窗口大小与屏幕位置。

#### 原生菜单与快捷键规范

| 快捷键 | 功能 | 实现机制 |
| :--- | :--- | :--- |
| `Cmd + W` | 隐藏主窗口并继续后台播放 | `windowShouldClose` 拦截并 `orderOut(nil)` |
| `Cmd + Q` | 真正退出应用 | 标准 `NSApp.terminate(_:)` |
| `Cmd + E` | 打开 / 关闭音效 Popover 面板 | 切换顶栏右侧音效 `NSPopover` |
| `Cmd + K` | 打开 / 关闭 AI 歌单维护助手 | 呼出右侧暗色 AI 歌单工作台抽屉 |
| `Cmd + ,` | 打开偏好设置窗口 | 唤起 `SettingsWindowController` |
| `Cmd + R` | 重新加载当前页面 | `webView.reload()` |
| `Cmd + [` / `Cmd + ]` | 后退 / 前进（同时支持触控板双指轻扫） | `webView.goBack()` / `goForward()`，`allowsBackForwardNavigationGestures = true` |
| `Cmd + F` | 聚焦 YouTube Music 站内搜索框 | JS Bridge 触发搜索框焦点 |
| `Cmd + L` | 喜欢 / 取消喜欢当前曲目 | JS Bridge 触发播放器点赞按钮并同步点赞状态 |
| `Cmd + Shift + C` | 复制当前曲目干净分享链接 | 提取 `videoId` 组装 `https://music.youtube.com/watch?v=...` 写入 `NSPasteboard` |
| `Cmd + +` / `-` / `0` | 缩放页面 / 重置缩放 | 调节 `webView.pageZoom` 并持久化 |
| `Space` | 播放 / 暂停（非输入框焦点时） | YouTube Music 原生键盘事件 |

---

### 3.2 纯 Dock 后台常驻与系统「播放中」联动

#### 后台常驻与防 App Nap 节流
1. **关闭不退出**：`MainWindowController` 实现 `NSWindowDelegate.windowShouldClose(_:)`，执行 `sender.orderOut(nil)` 返回 `false`。点击 Dock 图标时，`AppDelegate.applicationShouldHandleReopen(_:hasVisibleWindows:)` 检测无可见窗口后立即调用 `makeKeyAndOrderFront(nil)` 恢复主窗口。
2. **防止后台卡顿与休眠断流**：当 `PlaybackStateStore.isPlaying == true` 时，通过 `ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "YouTube Music background audio playback")` 获取活动令牌，阻止 macOS App Nap 对隐藏窗口的 WebContent 进程降频或挂起定时任务；暂停超过 5 秒后自动 `endActivity` 释放能耗。
3. **Dock 右键菜单（`applicationDockMenu`）**：
   - 顶行（禁用态信息项）：显示当前曲目（如 `正在播放：All I Want for Christmas Is You`）
   - 分隔线
   - `播放 / 暂停`（动态文案）
   - `下一首` / `上一首`
   - `喜欢当前歌曲`（带 `♥` 实时勾选态，支持一键点赞/取消）
   - `复制歌曲链接`（自动剥离多余跟踪参数）
   - 分隔线
   - `音效` 子菜单（快速切换关闭 / 智能音效 / 常用预设）
   - `睡眠定时` 子菜单（关闭 / 15 分钟 / 30 分钟 / 60 分钟 / 播完本曲，倒计时中显示剩余分钟）

#### macOS 控制中心「播放中（Now Playing）」协同策略
在 macOS 中，`WKWebView` 的 WebContent 进程**原生接入**了系统 `MediaRemote` 服务，而 YouTube Music 网页版完整实现了 W3C `navigator.mediaSession` API（含曲名、歌手、专辑、高清封面、播放态与 `play/pause/previoustrack/nexttrack/seekto` 回调）。

> **关键架构决策（MediaSession-First，避免双端抢占）**：  
> 如果在宿主 Swift 进程中再重复写入 `MPNowPlayingInfoCenter.default()`，会与 WebKit 内置的 Now Playing 客户端竞争系统焦点，导致控制中心卡片闪烁、进度条跳动或媒体键失效。因此本客户端采用 **MediaSession 优先协同方案**：
> 1. 由 WebKit 原生向 macOS Control Center、锁屏、媒体键与 AirPods 发布 Now Playing 会话，确保进度条拖动、高清专辑封面和原生毛玻璃卡片 100% 流畅一致。
> 2. `bridge-core.js` 对 `navigator.mediaSession` 与 `<video>` 进行非侵入式状态观察（Proxy/Hook `metadata` 与 `playbackState` 及 `<video>` `timeupdate`/`play`/`pause` 事件），将结构化曲目状态实时镜像给 Swift 侧 `PlaybackStateStore`，用于驱动 Dock 右键菜单、顶栏曲目标题与 App Nap 令牌。
> 3. 同时验证 `seekto` / `previoustrack` / `nexttrack` action handler 在切歌与后台隐藏状态下始终有效，必要时在 JS 侧补充兜底转发。

---

### 3.3 WebKit 认证、路由与网页保活

#### Google 登录兼容性
- **User-Agent 策略**：构造标准 macOS Safari 桌面版 User-Agent（动态读取系统 Safari/WebKit 版本号格式，例如 `Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Safari/605.1.15`），避免 Google 登录页触发「此浏览器或应用可能不安全」拦截。
- **持久化存储**：使用稳定的 `WKWebsiteDataStore.default()`（Cookie 与 IndexedDB 落盘于 `~/Library/WebKit/com.chenlcme.mac-youtube-music/`），保证重启及重新编译覆盖安装后登录态不丢失。
- **OAuth 弹窗处理**：实现 `WKUIDelegate.webView(_:createWebViewWith:configuration:navigationAction:windowFeatures:)`。当点击 Google 登录、切换品牌账号或二次验证弹出新窗口时：
  - 若目标属于 Google/YouTube 认证域，则创建一个使用相同 `configuration`（共享会话与 `window.opener`）的模态子窗口承载登录流程，认证完成网页调用 `window.close()` 时通过 `webViewDidClose(_:)` 自动关闭。
  - 若为普通站外新标签页链接，则直接交由 `NSWorkspace.shared.open(_:)` 在系统默认浏览器打开。

#### 域名导航白名单
- **应用内打开**：`*.youtube.com`（含 `music.youtube.com`、`accounts.youtube.com`、`consent.youtube.com`）、`accounts.google.com`、`consent.google.com`、`myaccount.google.com`、`gds.google.com`、`ogs.google.com`、`*.gstatic.com`。
- **外部浏览器打开**：所有其他 `http://` / `https://` 顶级导航链接（如艺人官网、社交账号、帮助条款等）。

#### 防自动暂停保活（Keep-Alive Watchdog）
- **触发问题**：YouTube Music 连续播放约 30–60 分钟无人工点击后，会弹出 `ytmusic-you-there-renderer`（「视频已暂停，是否继续观看/收听？」）并强行暂停音频。
- **轻量化实现**：
  1. 使用 `MutationObserver` 精准监听 DOM 中 `ytmusic-you-there-renderer` / `tp-yt-paper-dialog` 出现，一旦匹配确认按钮（`yt-button-renderer`），自动触发点击并恢复播放（仅在被弹窗打断时恢复，绝不干扰用户主动暂停）。
  2. 每 10 分钟在非活跃播放状态下向页面派发一次无副作用的用户保活时间戳更新，降低弹窗触发频率。
  3. 支持在设置窗口中实时开关（默认开启）。

#### 断网唤醒自动恢复与启动页面记忆
- **网络恢复与唤醒重连**：
  - 使用 `Network.NWPathMonitor` 监听系统网络可达性变化，并订阅 `NSWorkspace.didWakeNotification`（系统休眠唤醒）。
  - 若 `WKWebView` 因切换代理节点、休眠断网停留在加载失败错误页或离线提示态，当网络恢复 `.satisfied` 后延迟 `1.5s` 自动执行 `webView.reload()`，无需用户手动按 `Cmd+R`。
- **启动恢复上次停留页面**：
  - 监听主文档 URL 变化，防抖持久化最近访问的有效 `https://music.youtube.com/...` 地址（排除登录/重定向中间页）。
  - 在设置中可开关「启动时恢复上次停留页面」（默认开启），再次打开应用直接回到上次的歌单或专辑页。

---

### 3.4 双层音频与智能音效引擎（Core DSP Architecture）

这是本客户端最具差异化的核心模块。YouTube Music 在 macOS WebKit 中通过 **MSE（Media Source Extensions）** 播放音频，`<video class="video-stream html5-main-video">` 的源地址为同源 `blob:https://music.youtube.com/...`，因此可被 Web Audio API `AudioContext.createMediaElementSource(video)` 无 CORS 污染地完整接入，**无需任何第三方虚拟声卡驱动**。

#### 3.4.1 音频信号流图（DSP Signal Chain）

```mermaid
flowchart LR
    Src["&lt;video&gt; MSE Stream<br/>(same-origin blob:)"] --> MES["MediaElementAudioSourceNode"]
    MES --> Router{"Bypass Switch<br/>(全关闭时直通)"}

    Router -->|Bypass = ON| Dest["AudioContext.destination"]

    Router -->|Active DSP| S1Pre["Stage 1: Preamp GainNode<br/>AutoEq Headroom (-12..0 dB)"]
    S1Pre --> S1PEQ["Stage 1: N × BiquadFilterNode<br/>耳机声学校准 Parametric EQ<br/>(PK / LSC / HSC)"]

    S1PEQ --> S2EQ["Stage 2: 10-Band BiquadFilter<br/>32Hz ~ 16kHz<br/>智能曲线 / 风格预设 / 手动 EQ"]
    S2EQ --> S2Width["Stage 2: Mid-Side Width<br/>声场宽度矩阵 (0.5x ~ 1.5x)"]
    S2Width --> S2Loud["Stage 2: Dynamics + Makeup<br/>动态响度均衡"]

    S2Loud --> FadeGain["Micro-Fade & Sleep Fade GainNode<br/>播放/暂停 60ms 淡入淡出<br/>睡眠定时最后 15s 平滑淡出"]
    FadeGain --> Limiter["Safety Soft Limiter<br/>threshold -1dB / ratio 20:1<br/>双层叠加防削波"]
    Limiter --> Analyser["AnalyserNode<br/>FFT 2048<br/>智能分析 & 面板频谱"]
    Limiter --> Dest
```

#### 3.4.2 第一层：耳机声学校准（Headphone Acoustic Calibration）

不同耳机存在明显的物理声学频响特征（例如 **Bose QC45** 在 6 kHz 附近存在明显高频齿音峰、200 Hz 附近略显浑浊、2–4 kHz 人声段略凹）。第一层采用行业通用的 **AutoEq Parametric EQ（哈曼目标曲线校准）** 对耳机声底进行线性化修复。

- **数据结构（Swift & JSON）**：
  ```swift
  enum ParametricFilterType: String, Codable, Sendable {
      case peaking = "PK"
      case lowShelf = "LSC"
      case highShelf = "HSC"
  }

  struct ParametricFilter: Codable, Hashable, Sendable, Identifiable {
      var id: UUID = UUID()
      let type: ParametricFilterType
      let frequency: Double   // 20.0 ... 20000.0 Hz
      let gain: Double        // -24.0 ... +24.0 dB
      let q: Double           // 0.1 ... 20.0
  }

  struct HeadphoneProfile: Codable, Hashable, Sendable, Identifiable {
      let id: String
      let brand: String
      let model: String
      let targetCurve: String // e.g. "Harman Over-Ear 2018" / "Harman In-Ear 2019"
      let preampDB: Double    // 防削波前置衰减，如 -6.2
      let filters: [ParametricFilter]
      let isBuiltIn: Bool
  }
  ```
- **内置精选耳机库**（打包于 `Resources/Audio/headphone_profiles.json`）：
  - **Bose**：QuietComfort 45 (QC45)、QuietComfort Ultra、QC35 II、NC 700
  - **Apple**：AirPods Pro (2nd Gen)、AirPods Max、AirPods (3rd / 4th Gen)、MacBook Pro 内置扬声器补偿
  - **Sony**：WH-1000XM5、WH-1000XM4、WF-1000XM5
  - **Sennheiser**：Momentum 4 Wireless、HD 600、HD 650、IE 200
  - **其他热门**：Audio-Technica ATH-M50x、Beyerdynamic DT 770 Pro (80Ω)、Beats Studio Pro、Moondrop Blessing 3
- **标准 AutoEq `.txt` 导入解析器（`AutoEQParser`）**：
  - 支持直接导入 [autoeq.app](https://autoeq.app) 导出的标准 EqualizerAPO ParametricEQ 文本格式：
    ```text
    Preamp: -6.2 dB
    Filter 1: ON LSC Fc 105 Hz Gain 1.8 dB Q 0.70
    Filter 2: ON PK Fc 210 Hz Gain -2.1 dB Q 1.15
    Filter 3: ON PK Fc 3200 Hz Gain 3.4 dB Q 1.80
    Filter 4: ON PK Fc 6100 Hz Gain -4.8 dB Q 3.20
    Filter 5: ON HSC Fc 10000 Hz Gain -1.9 dB Q 0.70
    ```
  - 解析规则：忽略注释与 `OFF` 滤波器；兼容 `LS`/`LSC`/`LSQ`、`HS`/`HSC`/`HSQ`、`PK`；自动校验频点/增益/Q 值合法性；若文件未提供 `Preamp`，自动计算该组滤波器组合的最大峰值增益并推导安全前置衰减。
  - 导入后的用户自定义耳机配置持久化至 `~/Library/Application Support/MacYouTubeMusic/headphone_profiles_custom.json`，支持重命名和删除。

#### 3.4.3 第二层：智能音效与风格调音（Smart Adaptive Sound & Style EQ）

第二层提供三种互斥工作模式，均可自由叠加在第一层耳机校准之上：
1. **关闭（Flat / 原声）**：第二层 10 段归零，仅保留耳机校准（若第一层也关闭则进入硬件级 Unity Bypass）。
2. **智能音效（Smart Adaptive Sound）**：本地零延迟实时分析音频频谱与动态特征，为每首歌动态微调曲线。
3. **风格预设 & 10 段自定义均衡器**：
   - 固定 10 段中心频点：`32 Hz`、`64 Hz`、`125 Hz`、`250 Hz`、`500 Hz`、`1 kHz`、`2 kHz`、`4 kHz`、`8 kHz`、`16 kHz`（`BiquadFilterNode` peaking, `Q ≈ 1.41`）。
   - 内置精选风格预设：**清澈人声（Vocal）**、**澎湃低音（Bass Boost）**、**流行（Pop）**、**摇滚（Rock）**、**电子（Electronic）**、**古典（Classical）**、**现场声场（Live Stage）**、**深夜柔和（Late Night）**，以及**自定义（Custom）**。

#### 3.4.4 智能音效算法详细设计（Smart Sound DSP Spec）

智能音效的设计原则是**「自然耐听、绝不发闷、绝不抽吸（No Pumping）」**，运行在 `audio-engine.js` 内：

1. **五维感知频段能量提取（`AnalyserNode`, `fftSize = 2048`, `10 Hz` 采样周期）**：
   - 将 FFT 幅度谱聚合为 5 个心理声学子带：
     - **Sub-Bass** (`20–80 Hz`)
     - **Bass** (`80–250 Hz`)
     - **Low-Mid** (`250–800 Hz`)
     - **Presence / Vocal** (`800–4000 Hz`)
     - **Air / Brilliance** (`4000–16000 Hz`)
   - 跳过静音段（总 RMS 低于 `-52 dBFS` 时冻结当前补偿参数，防止歌间空白期误判）。
   - 采用双时间常数指数移动平均（EMA）：快包络 $\tau_{\text{fast}} = 0.8\text{ s}$ 捕捉瞬态与节拍特征，慢包络 $\tau_{\text{slow}} = 4.0\text{ s}$ 稳定刻画整首歌的音色基调；切歌事件触发时自动将 EMA 软重置，约 1.5 秒内自然收敛至新曲目曲线。
2. **相对频谱倾斜校正（Spectral Tilt Correction）**：
   - 计算各子带相对全频段均值的能量差，与目标听感参考曲线（温暖略饱满的低频、清澈通透的中高频、柔和不刺耳的高频）求偏差 $\Delta E_k$。
   - 按阻尼比例系数映射至 10 段 EQ 目标增益，并严格限幅在 $[-3.5\text{ dB}, +4.5\text{ dB}]$ 范围内，避免过度修饰破坏优质母带。
3. **风格听感特征微调（Vibe Classification Heuristics）**：
   - **人声/抒情/民谣特征**（中频占比高、低频瞬态平缓）：小幅提升 `2k–4kHz` 人声明亮度与 `8k–16kHz` 空气感，轻柔压低 `250Hz` 浑浊感。
   - **低频律动/电子/说唱特征**（Sub-Bass 占比高且低频瞬态峰值因子高）：收敛 `250Hz` 避免轰头，增强 `64Hz` 下潜弹性并适度拓宽声场（Stereo Width `1.12x`）。
   - **高密度摇滚/金属特征**（全频高能量、低波峰因子）：轻微柔化 `4kHz` 刺耳区（`-1.5 dB`）缓解长时间听觉疲劳。
   - 实时生成简短状态标签回传至 Popover（如「抒情声学 · 人声通透优化」「节拍律动 · 低频弹性增强」），让用户直观感知智能引擎正在工作。
4. **智能响度均衡（Adaptive Loudness Leveling）**：
   - 基于 K 加权近似 RMS 估算当前感知响度，以慢速时间常数 $\tau = 3.0\text{ s}$ 将输出推向目标响度基准，补偿范围限制在 $[-4.0\text{ dB}, +4.0\text{ dB}]$，有效抚平不同专辑、MV 与官方音源之间的音量落差。
5. **三档强度可调**：支持 **柔和（Subtle, `0.6x`）**、**均衡（Balanced, `1.0x`，默认）**、**澎湃（Vivid, `1.35x`）** 缩放系数。
6. **无爆音切换与防削波保护**：
   - 所有 `BiquadFilterNode.gain`、`GainNode.gain` 参数变更一律采用 `setTargetAtTime(target, now, 0.20)` 指数平滑过渡（手动拖滑块时采用 `0.025s` 响应），杜绝切预设时的「啪嗒」爆音。
   - 末端串联软限幅器（`DynamicsCompressorNode`: `threshold = -1.0 dB`, `knee = 6 dB`, `ratio = 20`, `attack = 0.001 s`, `release = 0.08 s`），彻底防止双层增益叠加导致数字削波失真。

#### 3.4.5 输出设备感知、防公放自动暂停与睡眠定时

1. **CoreAudio 输出设备监听与自动切换校准（`AudioOutputDeviceMonitor`）**：
   - 通过 `CoreAudio` 监听 `kAudioHardwarePropertyDefaultOutputDevice` 变更，读取当前设备的 `UID`、显示名称（`kAudioDevicePropertyDeviceNameCFString`）与传输类型（`kAudioDevicePropertyTransportType`：蓝牙 / USB / 内置扬声器 / AirPlay）。
   - **设备-校准自动记忆**：持久化 `[deviceKey: HeadphoneCalibrationBinding]` 映射表。当用户在某输出设备上手动开启、切换或关闭第一层耳机校准时，自动记为该设备的专属偏好；下次切回该设备时静默自动切换，杜绝把 Bose QC45 的反相曲线误套在 MacBook 外放上。
   - **首次连接智能预匹配**：对尚未手动绑定的新设备，按关键词模糊匹配内置耳机库（如含 `QC45` / `QuietComfort 45` → 匹配 Bose QC45；含 `AirPods Pro` → AirPods Pro 2；含 `WH-1000XM5` → Sony XM5），并在音效面板底部展示当前设备与匹配状态（如 `🎧 Bose QC45 · 已自动匹配`）。可在设置中一键开关。
2. **耳机断开 / 切回外放自动暂停（防公放社死）**：
   - 当检测到默认输出设备从**外部耳机/蓝牙设备**切换为 **Mac 内置扬声器（`kAudioDeviceTransportTypeBuiltIn` 且非有线耳机插孔）**，且 `PlaybackStateStore.isPlaying == true` 时，立即通过 JS Bridge 触发 `pause`（并执行微淡出），防止办公室或安静环境下突然外放。支持在设置中开关（默认开启）。
3. **播放/暂停 60ms 平滑微淡入淡出 & 睡眠定时淡出**：
   - **微淡入淡出**：在 Web Audio 链路末端（限幅器之前）串联 `fadeGain` 节点；监听播放恢复与原生发起暂停指令时，执行 `60ms` 平滑增益斜坡（`linearRampToValueAtTime`），消除硬切瞬间的机械「咔哒」声。
   - **睡眠定时（`SleepTimerController`）**：支持 `15 分钟`、`30 分钟`、`45 分钟`、`60 分钟` 及 `播完当前曲目` 模式（入口位于顶部「播放」菜单、Dock 右键菜单与音效面板底部精简计时徽章）。时间模式在最后 `15 秒` 下发 `sleepFadeOut(duration: 15)` 平滑淡出至静音后自动暂停并复位增益；「播完当前曲目」模式在检测到曲目切换事件瞬间立即暂停。

#### 3.4.6 音频引擎健壮性与功耗控制
- **元素单次绑定与重建恢复**：使用 `WeakMap<HTMLMediaElement, AudioGraphHandle>` 记录已绑定的 `<video>`，配合 `MutationObserver` 自动捕获页面重载后的新媒体元素；监听 `play` 事件确保 `AudioContext.state === 'suspended'` 时自动 `resume()`。
- **按需遥测降耗**：
  - 仅当音效 Popover 处于**打开状态**时，才按 `20 fps` 向 Swift 回传轻量 JSON 频谱帧（32 柱归一化数组）与当前智能曲线 10 段实时增益。
  - Popover 关闭且智能音效关闭时，停止所有定时循环（`0%` JS 额外开销）；Popover 关闭但智能音效开启时，仅保留 `10 Hz` 内部计算且零 IPC 通信。

---

### 3.5 Swift ↔ JavaScript 双向通信协议

所有 JS → Swift 消息通过 `WKUserContentController` 注册命名通道 `ytmBridge`（单入口路由 `{ type, payload }`），Swift → JS 通过受控方法调用 `window.__ytmNative.dispatch(type, payload)`。

| 方向 | `type` | Payload 概要 | 用途 |
| :--- | :--- | :--- | :--- |
| JS → Swift | `playbackState` | `{ isPlaying, title, artist, album, artworkURL, videoId, isLiked, currentTime, duration }` | 更新 `PlaybackStateStore`、Dock 菜单、顶栏标题、封面主色与 App Nap 令牌 |
| JS → Swift | `audioTelemetry` | `{ spectrum: [Float](32), adaptiveBands: [Float](10), vibeKey, loudnessDeltaDB, headroomClipped }` | 驱动音效 Popover 实时频谱与智能动态曲线（仅面板打开时发送） |
| JS → Swift | `audioReady` | `{ attached: Bool, sampleRate: Int }` | 确认 Web Audio 管线成功挂载，触发初始配置下发 |
| Swift → JS | `command` | `{ action: "playPause" \| "pause" \| "next" \| "prev" \| "toggleLike" \| "focusSearch" }` | Dock 菜单 / 快捷键 / 耳机断开防外放控制 |
| Swift → JS | `sleepFade` | `{ action: "fadeOut" \| "reset", durationSec: Double }` | 睡眠定时最后 15 秒平滑淡出或取消复位 |
| Swift → JS | `applyAudioConfig` | 完整双层音效配置 JSON（含 Bypass、HeadphoneProfile、SmartMode、StyleBands、Width、Loudness、MicroFade） | 实时无爆音更新 Web Audio 图 |
| Swift → JS | `setTelemetryEnabled` | `{ enabled: Bool }` | Popover 打开/关闭时启停实时频谱回传 |
| Swift → JS | `setKeepAlive` | `{ enabled: Bool }` | 实时开关防自动暂停保活 |
| Swift → JS | `playlistRequest` | `{ requestId, op: "listPlaylists" \| "getTracks" \| "searchTrack" \| "playTrack" \| "addTrack" \| "createPlaylist" \| "applyMutations", params }` | 复用同源会话搜歌、直接触发主播放器试听、单首加单及批量变更 |
| JS → Swift | `playlistResponse` | `{ requestId, ok, data, error }` | 回传歌单列表、实库核验曲目、试听触发结果或写入结果 |

---

### 3.6 网络代理与偏好设置（`ProxySettingsStore`）

#### 代理数据模型与生效机制
- **模式枚举**：
  - `.system`（默认）：`websiteDataStore.proxyConfigurations = []`，完全遵循 macOS 系统代理（HTTP/SOCKS/PAC）与 TUN 虚拟网卡。
  - `.http`：构造 `ProxyConfiguration(httpCONNECTProxy: NWEndpoint.hostPort(host: .init(host), port: .init(integerLiteral: port)))`。
  - `.socks5`：构造 `ProxyConfiguration(socksv5Proxy: NWEndpoint.hostPort(host: .init(host), port: .init(integerLiteral: port)))`。
- **认证与凭证安全**：
  - `mode`、`host`、`port`、`authEnabled`、`username` 存于 `UserDefaults`。
  - **Keychain 惰性访问策略**：仅当用户显式开启「需要身份验证」并填写密码时，才读写 Keychain；避免未开启代理认证的本地 ad-hoc 签名构建频繁触发 macOS Keychain 授权弹窗。
- **代理测试与生效**：
  - 设置面板内置「测试连接」按钮：创建一个配置了相同代理参数的临时 `URLSessionConfiguration`（`ephemeral`），向 `https://music.youtube.com/generate_204` 发起 `HEAD`/`GET` 请求（超时 6 秒），展示连通状态与延迟毫秒数（如 `已连接 · 138 ms`）。
  - 点击「应用」后更新 `WKWebsiteDataStore.default().proxyConfigurations`，并提示或自动平滑重载当前页面使新连接全部经由新代理通道。

---

### 3.7 中英文双语本地化策略
- `Package.swift` 声明 `defaultLocalization: "en"`，资源目录包含：
  - `Resources/Localization/en.lproj/Localizable.strings`
  - `Resources/Localization/zh-Hans.lproj/Localizable.strings`
- 通过强类型 `L10n` 封装 `NSLocalizedString(..., bundle: .module, comment: "")`，覆盖应用菜单、Dock 菜单、音效面板全部文案、智能音效状态提示、预设名称及偏好设置表单，自动跟随 macOS 系统首选语言。

---

### 3.8 AI 歌单维护助手（OpenAI / Claude 兼容协议）

#### 3.8.1 多协议 LLM 客户端（`LLMClient`）
支持用户自行填写 Base URL、API Key 与模型名称，覆盖云端官方、第三方中转与本地模型：

| 协议模式 | 请求路径 | 鉴权头 | 典型兼容服务 |
| :--- | :--- | :--- | :--- |
| **OpenAI 兼容** | `{baseURL}/chat/completions`（自动兼容末尾是否带 `/v1`） | `Authorization: Bearer {apiKey}` | OpenAI、DeepSeek、OpenRouter、Gemini OpenAI 兼容端点、硅基流动、One-API、Ollama / LM Studio |
| **Claude (Anthropic) 兼容** | `{baseURL}/v1/messages`（自动归一化路径） | `x-api-key: {apiKey}` + `anthropic-version: 2023-06-01` | Anthropic 官方及各类 Claude 兼容 API 网关 |

- **凭证与网络代理**：
  - `protocolType`、`baseURL`、`modelName`、`useAppProxy` 存于 `UserDefaults`；`apiKey` 仅在用户主动填写时惰性存入 macOS Keychain。
  - `URLSessionConfiguration` 根据 `useAppProxy` 自动继承应用内 HTTP / SOCKS5 代理配置（使用 `connectionProxyDictionary`），或跟随系统代理。
  - 设置页提供「测试模型连接」按钮，发送极简探针请求校验 Base URL、鉴权与模型名称是否可用并展示耗时。

#### 3.8.2 多轮对话与 Tool Calling 编排架构

采用**多轮对话 + 客户端本地 Tool Calling** 模式（OpenAI `tools` 与 Claude `tools` 协议统一抽象为 `LLMToolDefinition`），让用户像跟懂音乐的朋友聊天一样不断微调需求、边听边选：

| 本地工具名 | 权限级别 | 作用 |
| :--- | :--- | :--- |
| `get_current_track` | 只读自动执行 | 获取当前正在播放的歌曲信息（支持「找几首跟我现在听的这首风格类似的歌」） |
| `list_playlists` | 只读自动执行 | 读取用户自建歌单列表（供模型了解现有歌单结构） |
| `get_playlist_tracks` | 只读自动执行 | 读取目标歌单曲目明细（`videoId`、`setVideoId`、歌名、艺人、时长） |
| `search_tracks` | 只读自动执行 | 批量检索 YouTube Music 实库（优先匹配官方纯音频版），返回经核验的真实曲目并在对话气泡内渲染为**交互式试听曲目卡片** |
| `propose_playlist_diff` | 写前预览（不直接落库） | 生成批量移除/重排/新建歌单的提案，在对话流内渲染为**可逐首勾选的 Diff 确认卡** |

```mermaid
sequenceDiagram
    participant User as 用户 (AI 对话抽屉)
    participant Chat as AIPlaylistAssistantStore (Swift)
    participant LLM as LLM (OpenAI / Claude 兼容)
    participant YTM as playlist-api.js (WKWebView 同源)

    User->>Chat: 发送自然语言（如「搜几首适合深夜戴 QC45 听的氛围电子」）
    Chat->>LLM: 多轮对话上下文 + Tool Definitions
    LLM-->>Chat: tool_call: search_tracks(queries=[...])
    Chat->>YTM: 同源 /youtubei/v1/search 核验每首真实 videoId
    YTM-->>Chat: 返回实库存在的曲目（含封面、时长、videoId）
    Chat->>LLM: tool_result（已核验曲目列表）
    LLM-->>Chat: 推荐说明 + 展示曲目卡片
    Chat-->>User: 对话气泡内展示「可试听 + 一键加入歌单」曲目列表

    User->>Chat: 点击某首歌的「▶ 试听」
    Chat->>YTM: playTrack(videoId)（直连主播放器与双层音效）
    User->>Chat: 满意，点击「+ 加入歌单」或继续追问「再找几首更轻快的」
    Chat->>YTM: addTrack(playlistId, videoId) -> 返回 ✓ 已加入
```

#### 3.8.3 对话内交互卡片与安全红线
- **两类内嵌富交互卡片**：
  1. **搜歌试听卡片（Track Audition Card）**：展示封面、歌名、艺人、时长、推荐理由；每首带 **「▶ 试听 / ❚❚ 试听中」**（与主播放器状态实时双向同步，且完整经过 Bose QC45 校准 + 智能音效链路）以及 **「+ 加入歌单」**（写入顶部选定的目标歌单，支持单首点选或「全部加入」）。
  2. **批量维护 Diff 卡片（Inline Diff Card）**：当用户要求「语义去重体检」「情绪曲线重排」「清理风格跑偏曲目」时，在对话流内直接生成带勾选框与单首试听按钮的 Diff 卡片，确认后才限速写入。
- **同源接口读写（`playlist-api.js`）**：
  - 在 `music.youtube.com` 同源上下文读取 `window.ytcfg.data_` 中的 `INNERTUBE_API_KEY`、`INNERTUBE_CONTEXT` 及 Cookie `SAPISID`（生成标准 `SAPISIDHASH` 请求头），复用已登录会话调用 `/youtubei/v1/browse`、`/youtubei/v1/search`、`/youtubei/v1/playlist/create` 与 `/youtubei/v1/browse/edit_playlist`。
  - 试听采用 YouTube Music SPA 无刷新切歌（派发内部导航或更新播放队列），保持界面流畅且音频引擎不断连。
- **绝对安全边界**：
  - **写操作必须由用户显式触发**：LLM 自身无直接删歌或改单工具，单首加入由用户点击「+ 加入」，批量删除/重排必须通过 Diff 卡片点击确认。
  - **上下文轻量化与容错**：长对话自动压缩历史工具载荷防止 Token 膨胀；若 YouTube Music 内部字段变动导致读写异常，安全提示并回退，绝不影响听歌主链路。

---

## 4. UI / UX 视觉设计规范（"Obsidian Acoustics"）

为了达到精致的 macOS 原生质感，界面设计遵循以下视觉语言：

### 4.1 色彩系统与材质
| 角色 | 色值 / 材质 | 使用场景 |
| :--- | :--- | :--- |
| **主窗口黑曜石基色** | `#030303` | 顶栏背景、窗口底色，与 YouTube Music 顶栏零色差衔接 |
| **弹出面板材质** | `NSVisualEffectView(.popover)` + `rgba(22, 22, 25, 0.84)` | 音效 Popover 背景，呈现细腻深色毛玻璃景深 |
| **卡片层次底色** | `rgba(255, 255, 255, 0.045)` + `1px solid rgba(255, 255, 255, 0.08)` | 第一层/第二层音效分组卡、设置面板分组 |
| **主文字 / 次文字** | `rgba(255,255,255,0.92)` / `rgba(255,255,255,0.52)` | 标题、标签与说明文字 |
| **音乐主强调色** | `#FF3B5C`（温和绯红，呼应 YouTube Music 品牌） | 选中预设胶囊、播放状态、手动 EQ 滑块激活色 |
| **声学校准强调色** | `#38BDF8`（冷静监听蓝） | 第一层耳机 AutoEq 频响曲线、校准启用标识 |
| **智能声学强调色** | 渐变 `#A78BFA → #38BDF8`（紫蓝极光） | 智能音效激活态光晕、实时自适应动态曲线 |
| **合成输出曲线** | `#FFFFFF`（高对比纯白带微光） | 第一层 + 第二层叠加后的最终频率响应总曲线 |
| **专辑封面环境微光（Ambient Glow）** | 从当前曲目封面提取主色并降饱和度至 `14%–22%` 透明度 | 仅轻柔晕染于音效 Popover 顶部与频谱背景，主窗口顶栏保持纯黑 `#030303`，支持在设置中关闭 |

### 4.2 字体与排版
- **界面字体**：macOS 系统 `SF Pro`（`.system(.body)` / `.subheadline` / `.caption`）。
- **数值显示**：所有频点（`6.1 kHz`）、增益（`-4.8 dB`）、Q 值、端口号与延迟毫秒强制开启等宽数字（`.monospacedDigit()`），确保拖动滑块与智能曲线跳动时文字零抖动。

### 4.3 核心界面布局摘要（详见配套交互原型）
1. **主窗口顶栏（32pt）**：左侧原生红黄绿按钮 + 居中淡雅曲目标题（可拖动窗口）+ 最右侧极简音效触发按钮（图标 + 激活态呼吸点）。
2. **音效工作室 Popover（`400pt` 宽）**：
   - **顶部 Header**：标题「音效工作室」+ 全局「对比原声 (A/B)」按住/切换按钮 + 总开关。
   - **实时频响可视化画布（`128pt` 高）**：对数频率坐标（`20Hz ~ 20kHz`，`±12dB` 网格），背景叠加轻柔 32 柱实时 FFT 频谱，前景同时绘制虚线监听蓝（耳机校准曲线）、渐变极光（智能/风格曲线）与实线纯白（合成总输出曲线）。
   - **Layer 1 · 耳机声学校准卡片**：开关 + 耳机选择器（支持按品牌/型号快速检索，默认置顶 Bose QC45 等热门款）+ Preamp 提示 + 「导入 AutoEq .txt」按钮。
   - **Layer 2 · 智能音效与风格卡片**：
     - 顶部「智能音效」高亮卡片（开关 + 实时风格识别徽章 + 柔和/均衡/澎湃三档强度）
     - 风格预设流式标签网格（原声、清澈人声、重低音、流行、摇滚、电子、古典、现场、深夜、自定义）
     - 可折叠的 10 段精密均衡器滑块区 + 声场宽度滑块 + 响度均衡开关。
   - **底部轻量状态条**：左侧展示当前 CoreAudio 输出设备及自动匹配状态（如 `🎧 Bose QC45 · 自动切换`），右侧提供精简睡眠定时开关/剩余时间徽章。
3. **偏好设置窗口（`Cmd+,`，`520pt` 宽）**：标准 macOS 分栏标签（`通用` / `网络代理` / `AI 模型`），原生分组表单样式，涵盖保活开关、输出设备自动切校准、耳机断开防外放暂停、启动恢复页面、封面环境微光、代理实时测速反馈，以及 OpenAI / Claude 兼容协议的 Base URL / API Key / 模型名配置与连通测试。
4. **AI 对话歌单抽屉（`Cmd+K`，右侧按需滑出 `400pt` 宽）**：平时完全隐藏，顶栏仅在音效按钮左侧放一枚极低调星标图标；展开后呈现多轮对话界面（顶部可切换目标加入歌单与当前 LLM 端点），AI 搜到的曲目以富卡片直接嵌在对话气泡中，支持**点击立即在主播放器试听**、**单首或批量加入歌单**，批量去重/重排则直接在对话流内嵌可视化 Diff 确认卡。

---

## 5. 仓库目录结构与 SwiftPM 打包方案

### 5.1 工程目录规划

```text
mac-youtube-music/
├── Package.swift                          # SwiftPM 工程定义 (macOS 14.0+, Swift 6)
├── Makefile                               # 快捷命令: make run / make app / make dmg / make test
├── docs/
│   └── TECHNICAL_DESIGN.md                # 本文档
├── scripts/
│   ├── bundle.sh                          # 编译 release 并组装 YouTube Music.app + ad-hoc 签名
│   ├── dmg.sh                             # 使用 hdiutil 生成带 Applications 软链的 .dmg
│   └── generate_icon.swift                # 程序化生成高分 .icns 应用图标（无需外部设计软件）
├── Sources/
│   └── MacYouTubeMusic/
│       ├── App/
│       │   ├── main.swift                 # AppKit 入口，显式设置 NSApplicationDelegate
│       │   ├── AppDelegate.swift          # 生命周期、Dock 菜单、App Nap 令牌、主菜单栏
│       │   └── MainMenuBuilder.swift      # 文件/编辑/视图/播放/音效/窗口标准 macOS 菜单
│       ├── Window/
│       │   ├── MainWindowController.swift # 32pt 暗色融合窗口与标题栏宿主
│       │   └── TitlebarView.swift         # SwiftUI 顶部融合栏（曲目标题 + 右侧音效按钮）
│       ├── Web/
│       │   ├── MusicWebViewController.swift
│       │   ├── NavigationPolicyHandler.swift
│       │   ├── AuthPopupWindowController.swift
│       │   └── JSBridgeCoordinator.swift
│       ├── Audio/
│       │   ├── AudioModels.swift          # ParametricFilter / HeadphoneProfile / StylePreset / AudioConfig
│       │   ├── AudioEngineStore.swift     # 双层音效状态管理、设备映射与持久化
│       │   ├── AudioOutputDeviceMonitor.swift # CoreAudio 输出设备监听与断连防外放暂停
│       │   ├── AutoEQParser.swift         # EqualizerAPO / AutoEq .txt 解析器
│       │   ├── BiquadMath.swift           # Swift 侧频率响应数学计算（驱动原生曲线绘制）
│       │   └── HeadphoneLibrary.swift     # 内置与用户导入耳机库管理
│       ├── Network/
│       │   ├── ProxyModels.swift
│       │   ├── ProxySettingsStore.swift   # WKWebsiteDataStore.proxyConfigurations 应用与测试
│       │   ├── NetworkRecoveryMonitor.swift # NWPathMonitor & 休眠唤醒自动恢复
│       │   └── KeychainStore.swift        # 仅代理开启密码认证时惰性读写
│       ├── Playback/
│       │   ├── PlaybackStateStore.swift   # 播放元数据、点赞状态与干净分享链接
│       │   ├── ArtworkColorExtractor.swift # 封面低饱和度环境微光主色提取
│       │   └── SleepTimerController.swift # 睡眠定时倒计时与 15s 平滑淡出调度
│       ├── AI/
│       │   ├── LLMModels.swift            # Protocol (OpenAI/Claude), EndpointConfig, PlaylistPlan
│       │   ├── LLMClient.swift            # OpenAI /chat/completions & Claude /v1/messages 适配器
│       │   └── AIPlaylistAssistantStore.swift # 歌单读取、实库核验、Diff 构造与确认执行
│       ├── UI/
│       │   ├── AudioStudio/
│       │   │   ├── AudioStudioPopoverView.swift
│       │   │   ├── FrequencyResponseChartView.swift
│       │   │   ├── HeadphonePickerSheet.swift
│       │   │   └── GraphicEQView.swift
│       │   ├── AIPlaylist/
│       │   │   ├── AIPlaylistChatDrawerView.swift
│       │   │   ├── ChatTrackCardView.swift
│       │   │   └── ChatDiffCardView.swift
│       │   └── Settings/
│       │       ├── SettingsWindowController.swift
│       │       ├── GeneralSettingsView.swift
│       │       ├── ProxySettingsView.swift
│       │       └── AISettingsView.swift
│       ├── Support/
│       │   └── L10n.swift                 # 中英双语本地化封装
│       └── Resources/
│           ├── Scripts/
│           │   ├── bridge-core.js         # MediaSession 镜像 / 快捷命令 / 防暂停保活
│           │   ├── playlist-api.js        # 同源歌单读取 / 实库搜索核验 / 确认后写入
│           │   └── audio-engine.js        # Web Audio API 双层 DSP + 智能音效引擎
│           ├── Audio/
│           │   └── headphone_profiles.json # 内置精选 AutoEq 耳机参数库（含 Bose QC45 等）
│           └── Localization/
│               ├── en.lproj/Localizable.strings
│               └── zh-Hans.lproj/Localizable.strings
└── Tests/
    └── MacYouTubeMusicTests/
        ├── AutoEQParserTests.swift
        ├── BiquadMathTests.swift
        ├── ProxySettingsTests.swift
        └── NavigationPolicyTests.swift
```

### 5.2 免 Xcode 本地构建与 `.app` 组装流程
1. `swift build -c release` 生成可执行二进制 `.build/release/MacYouTubeMusic` 及资源包 `MacYouTubeMusic_MacYouTubeMusic.bundle`。
2. `scripts/bundle.sh` 创建标准包目录：
   ```text
   dist/YouTube Music.app/
   └── Contents/
       ├── Info.plist                     # CFBundleDisplayName="YouTube Music", NSHighResolutionCapable=true, ATS 配置
       ├── MacOS/
       │   └── MacYouTubeMusic
       └── Resources/
           ├── AppIcon.icns
           └── MacYouTubeMusic_MacYouTubeMusic.bundle
   ```
3. 执行本地 ad-hoc 签名：`codesign --force --deep --sign - "dist/YouTube Music.app"`，确保 `WKWebView` 与系统媒体框架正常鉴权，并稳定保留 `WKWebsiteDataStore` 登录态。
4. 开发调试阶段支持 `make run` 快速编译调试包并启动应用；发布阶段支持 `make dmg` 生成拖拽安装镜像。

---

## 6. 风险评估与缓解措施

| 风险点 | 潜在影响 | 缓解策略 |
| :--- | :--- | :--- |
| **Web Audio 挂载与 YouTube `<video>` 生命周期变化** | 切歌或刷新后音效失效或静音 | 使用 `WeakMap` 防止重复 `createMediaElementSource` 抛错；`MutationObserver` 自动检测替换的 `<video>`；监听 `play` 事件自动 `AudioContext.resume()`；异常时自动回退直通绝不导致无声 |
| **双层高增益叠加引起数字削波爆音** | 同时开启重低音与耳机校准时出现破音 | 第一层强制应用 AutoEq Preamp 衰减；DSP 末端串联软限幅器（`-1 dBFS`）；前端面板显示削波余量预警 |
| **WebKit 隐藏窗口后挂起音频或 JS 定时器** | 关窗后台播放几分钟后停播或智能音效冻结 | 播放中持有 `ProcessInfo.beginActivity` 防 App Nap；隐藏窗口采用 `orderOut` 而非销毁视图层级 |
| **Google 登录风控拦截嵌入式浏览器** | 登录报错「浏览器不安全」 | 伪装标准桌面 Safari User-Agent；共享 `WKWebsiteDataStore` 承载 OAuth 弹窗 |
| **系统切换输出设备（如蓝牙耳机断连）导致 AudioContext 中断** | 切换蓝牙后声音异常或失真 | 监听 `AudioContext.onstatechange` 与 `interrupted` 状态，在设备恢复时自动重建/恢复音频上下文 |

---

## 7. 实施路线图与验收标准

### Milestone 1：核心壳体与原生系统集成（MVP）
- 搭建 SwiftPM 骨架、`Makefile` 与 `.app` 打包脚本，生成定制应用图标。
- 实现 32pt 暗色融合窗口、`WKWebView` 托管、Safari UA、OAuth 弹窗与站外链接分流。
- 完成 `bridge-core.js`、纯 Dock 后台常驻、App Nap 守护、Dock 右键控制、Now Playing 联动与防自动暂停保活。
- **验收**：成功登录 Google 账号、关窗后台连续播放无中断、控制中心「播放中」卡片与 AirPods 切歌及拖动进度条工作正常。

### Milestone 2：双层音频、设备感知与智能音效引擎
- 实现 `audio-engine.js` 双层 DSP 图、Bose QC45 等内置 AutoEq 耳机库、AutoEq `.txt` 导入解析器、60ms 播放微淡入淡出与智能自适应算法。
- 实现 CoreAudio 输出设备监听（`AudioOutputDeviceMonitor`）：按设备自动记忆/切换第一层耳机校准、耳机断开切回外放自动暂停，以及睡眠定时 15 秒平滑淡出。
- 完成顶栏右侧触发按钮与精美暗色 `AudioStudioPopoverView`（含封面环境微光、实时数学频响双曲线 + 32 柱频谱 + 10 段均衡器 + A/B 原声对比 + 底部输出设备与定时状态）。
- **验收**：连接/切换 Bose QC45 与内置扬声器时自动切换校准且断连自动暂停，切预设无爆音、大动态音乐无削波失真，支持导入外部 AutoEq `.txt` 立即生效。

### Milestone 3：代理配置、恢复机制、双语打磨与测试打包
- 完成设置窗口（`Cmd+,`）、HTTP/SOCKS5 独立代理配置（`WKWebsiteDataStore.proxyConfigurations`）与连通性测速。
- 完成断网/唤醒自动重连（`NWPathMonitor`）、启动恢复上次页面、快捷点赞（`Cmd+L`）与复制干净链接（`Cmd+Shift+C`）。
- 补全中英文双语本地化与单元测试（`AutoEQParserTests`、`BiquadMathTests`、`NavigationPolicyTests`）。
- 输出稳定 `.app` 与 `.dmg` 安装包。

### Milestone 4：对话式 AI 歌单维护助手（OpenAI / Claude 兼容）
- 实现设置页「AI 模型」分栏（支持切换 OpenAI / Claude 兼容协议、自定义 Base URL、Keychain API Key、模型名、复用应用内代理与连接测速）。
- 实现双协议 `LLMClient`（支持 OpenAI / Claude Tool Calling）与 `playlist-api.js`（同源读取歌单、实库 `videoId` 检索、SPA 触发主播放器试听、单首加单及限速批量写入）。
- 实现右侧按需滑出的多轮对话抽屉 `AIPlaylistChatDrawerView`（`Cmd+K`），内置**曲目试听加单卡片**（`ChatTrackCardView`）与**内嵌 Diff 确认卡**（`ChatDiffCardView`）。
- **验收**：可通过多轮对话让 AI 搜歌 → 在对话框点击试听（实时经由主播放器与双层音效播放）→ 满意一键加入指定歌单；也可通过对话发起语义去重并在内嵌 Diff 确认卡审核后写入。
