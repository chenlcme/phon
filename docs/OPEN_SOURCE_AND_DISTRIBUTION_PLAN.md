# 免费开源与独立直发改造方案（Open-Source & Direct Distribution Plan）

> **版本**：v2.1  
> **状态**：品牌与协议已定案（`Phon` / `io.github.chenlcme.phon` / `GPL-3.0-or-later` / 图标方案 B）  
> **定位**：完全免费开源（无功能阉割、无收费墙）+ macOS 独立直发 + 自愿赞赏（请作者喝杯咖啡 ☕）  
> **前置架构文档**：[TECHNICAL_DESIGN.md](TECHNICAL_DESIGN.md)

---

## 1. 方案定位与核心决策

### 1.1 为什么走「全免费开源 + 独立直发 + 自愿赞赏」

| 评估维度 | 现有架构 + 免费开源直发（选定） | 硬上 Mac App Store | YouTube Data API + IFrame 重写 |
| :--- | :--- | :--- | :--- |
| **核心能力完整度** | ✅ **100% 完整保留**（Process Tap 双层 DSP、AutoEq 校准、25 套智能音效、AI 歌单助手、保活、代理） | ❌ App Sandbox / 2.5.1 / 5.2.2 导致音频工作室与 AI 歌单基本保不住 | ❌ 大量版权曲 Error 150 禁嵌、禁后台播放、无推荐流、配额极紧 |
| **工程复杂度与维护成本** | ✅ **最轻**：无授权服务器、无发码/退款/税务运维、无付费墙边界维护 | ❌ 沙盒适配与反复申诉审核成本极高 | ❌ 重写量 5–10 倍且卡 Google API 审计 |
| **社区传播与信任感** | ✅ 零门槛免费用、代码完全透明、用户自愿请喝咖啡 | ⚠️ 审核受限 | ❌ 体验残缺 |

### 1.2 核心目标

1. **零妥协保留全部功能**：不设 Free / Pro 拆分，不加弹窗打扰，所有用户（下载安装包或自行源码编译）享受一致的完整体验。
2. **商标、合规与仓库卫生**：与 Google / YouTube 官方品牌清晰隔离，清理历史提交中的公司邮箱，补齐开源协议、隐私说明与第三方许可声明。
3. **顺滑的开源分发体验**：支持 GitHub Releases 一键下载（支持双架构 Universal Binary）与 Homebrew Cask；提供「零成本冷启动」与「Developer ID 公证 + Sparkle 自动更新」两档渐进式发布方案。
4. **体面的自愿赞赏入口**：通过 `.github/FUNDING.yml`、README 与应用内「关于」窗口提供低打扰的「请作者喝杯咖啡 ☕」链接（兼容国内与海外渠道）。

---

## 2. Phase 0：品牌隔离、标识符收拢与仓库卫生（开源前必做）

### 2.1 品牌与商标去关联

即便完全免费开源，直接叫 `YouTube Music` 并使用近似官方的图标，在 GitHub 公开传播后仍存在收到 Google / YouTube 商标投诉（DMCA / Trademark takedown）的风险。建议在开源前一次性完成品牌独立化（下文中以 `<AppName>`、`<app-slug>`、`com.<domain>.<app-slug>` 作为占位符）：

1. **独立原创名称**
   - 选用不含 `YouTube` 的原创品牌名（如 *Sonora / Velour / Nocturne / Harmonia / AcousticDeck* 等）。
   - 仓库简介、README 与应用内统一采用描述性副标题：`<AppName> — An unofficial, open-source macOS desktop client for YouTube Music. Not affiliated with Google or YouTube.`
2. **拆分双语文案里的「应用名」与「YouTube Music 网页服务名」**
   - **指代本应用**（全部替换为 `<AppName>`）：`appName`、`about`、`hideApp`、`quit`、`showMainWindow`、`resourcesMissing`、`audioPermissionRequired`、`NSAudioCaptureUsageDescription`。
   - **指代远端服务**（保留 `YouTube Music`）：`search`、`keepAlive`、`aiSignInHint`、`webLoading`、`webLoadFailed`、`aiNoPlaylists` 等。
   - 涉及文件：
     - `Sources/MacYouTubeMusic/Resources/Localization/en.lproj/Localizable.strings`
     - `Sources/MacYouTubeMusic/Resources/Localization/zh-Hans.lproj/Localizable.strings`
     - `scripts/bundle.sh`（`CFBundleDisplayName`、`CFBundleName`、`InfoPlist.strings`）
     - `scripts/dmg.sh`（`.app` 名称、卷名与 `.dmg` 文件名）
     - `Sources/MacYouTubeMusic/Audio/CoreAudioProcessTapEngine.swift`（Tap / Aggregate 设备名称）
     - `Sources/MacYouTubeMusic/App/AppDelegate.swift`（App Nap `reason` 描述）
3. **重绘原创应用图标**
   - 修改 `scripts/generate_icon.swift`（当前红底同心圆 + 白色播放三角与官方 YouTube Music 图标高度相似）。
   - 新图标可延续项目自身的 **Obsidian Acoustics** 视觉语言：黑曜石深色底 + 极光声波 / 声学频响曲线 / 耳机轮廓意象，做出独立辨识度。

### 2.2 统一 `AppIdentity` 常量（消除硬编码散落）

当前 `com.chenlcme.mac-youtube-music` 与 `MacYouTubeMusic` 分散在 11 处代码中，统一抽成 `AppIdentity`（优先从 `Bundle.main.bundleIdentifier` 读取，调试/单测用默认值兜底）：

| 当前硬编码位置 | 当前值 | 改造方向 |
| :--- | :--- | :--- |
| `scripts/bundle.sh` | `com.chenlcme.mac-youtube-music` / `YouTube Music.app` | 从配置文件/环境变量读取 `APP_NAME`、`BUNDLE_ID`、`EXECUTABLE_NAME` |
| `Sources/MacYouTubeMusic/Network/KeychainStore.swift` | `service = "com.chenlcme.mac-youtube-music"` | 使用 `AppIdentity.bundleID` |
| `Sources/MacYouTubeMusic/App/AppDelegate.swift` | `Logger(subsystem: ...)` | 使用 `AppIdentity.logSubsystem` |
| `Sources/MacYouTubeMusic/Audio/AudioEngineStore.swift` | `Logger` + `MacYouTubeMusic/headphone_profiles_custom.json` | 使用 `AppIdentity.appSupportDirectoryName` |
| `Sources/MacYouTubeMusic/Audio/TrackGenreResolver.swift` | `Logger` + `MacYouTubeMusic/track_genres_cache.json` | 同上 |
| `Sources/MacYouTubeMusic/Audio/AudioOutputDeviceMonitor.swift` | `Logger` | 使用 `AppIdentity.logSubsystem` |
| `Sources/MacYouTubeMusic/Audio/CoreAudioProcessTapEngine.swift` | `Logger` + `kAudioAggregateDeviceUIDKey` | 使用 `AppIdentity.bundleID` |
| `Sources/MacYouTubeMusic/Audio/ProcessTapAnalysis.swift` | `DispatchQueue(label: ...)` | 使用 `AppIdentity.queueLabel("audio-analysis")` |
| `Sources/MacYouTubeMusic/Network/NetworkRecoveryMonitor.swift` | `DispatchQueue(label: ...)` | 使用 `AppIdentity.queueLabel("network-recovery")` |
| `Sources/MacYouTubeMusic/Web/MusicWebViewController.swift` | `Logger` | 使用 `AppIdentity.logSubsystem` |
| `Sources/MacYouTubeMusic/Window/MainWindowController.swift` | `MacYouTubeMusicMainWindow` | 使用 `AppIdentity.mainWindowAutosaveName` |

### 2.3 Git 历史与开源文档卫生（高优先级检查）

1. **清理历史提交中的非个人邮箱**
   - 公开推送前，需确保所有提交历史仅包含个人 Git 身份信息。
   - **处理方式**：在确认个人项目权属清晰的前提下，新建干净的公开仓库初始提交，或使用 `git filter-repo` 将历史提交者邮箱统一替换为个人邮箱 / GitHub noreply 邮箱（`<id>+<user>@users.noreply.github.com`）。
2. **补齐开源仓库标准文档**
   - `README.md`（英文）+ `README.zh-CN.md`（中文）：截图 / 动图展示、核心特性、安装方式、从源码构建步骤、常见问题（含系统音频录制权限说明）、非官方免责声明、请作者喝杯咖啡入口。
   - `LICENSE`：主开源协议（见第 3.1 节）。
   - `THIRD_PARTY_LICENSES.md`：保留内置 AutoEq 耳机数据 MIT 协议全文（`Sources/MacYouTubeMusic/Resources/Audio/AutoEq-LICENSE.txt`，Copyright 2018-2022 Jaakko Pasanen）及后续引入依赖（如 Sparkle MIT）的许可声明。
   - `PRIVACY.md`：简明说明零埋点、不上传隐私数据、登录直连官方网页、Key 仅存本机 Keychain、智能音效仅向 `itunes.apple.com` 查询曲目流派。
   - `CONTRIBUTING.md` & `CHANGELOG.md`。
   - 更新 `docs/TECHNICAL_DESIGN.md`，使其与最新的 CoreAudio Process Tap + 智能曲风锁定实现保持一致。

---

## 3. Phase 1：开源协议与「请我喝杯咖啡」赞赏设计

### 3.1 开源协议选型

免费开源场景下，核心区别在于**是否希望防止别人拿你的代码闭源套壳去卖**：

| 协议 | 特点 | 适合态度 |
| :--- | :--- | :--- |
| **GPL-3.0-or-later（推荐）** | 任何人可免费使用、修改、分发，但衍生版必须同样以 GPL-3.0 开源；且与 Mac App Store 闭源分发条款冲突 | 免费开源共享给社区，同时**防止无良套壳者闭源改名拿去卖钱**（IINA、AltTab 等大量知名 macOS 免费开源软件均采用 GPL） |
| **MIT** | 最宽松，允许任意商用与闭源二次分发，仅需保留版权声明 | 追求极致宽松、不在意第三方闭源复用 |

### 3.2 「帮我买杯咖啡 ☕」赞赏渠道搭配

不用搭任何后端、零维护成本，同时覆盖海外与国内用户：

| 渠道 | 适用人群 | 接入方式 |
| :--- | :--- | :--- |
| **GitHub Sponsors**（或 **Buy Me a Coffee** / **Ko-fi**） | 海外用户（信用卡 / PayPal / Apple Pay） | 配置 `.github/FUNDING.yml`，仓库顶部自动显示 `Sponsor` 按钮；同时在 README 放徽章 |
| **爱发电（Afdian）** / **微信·支付宝赞赏码** | 国内用户（微信 / 支付宝） | 爱发电可直接填进 `.github/FUNDING.yml` 的 `custom` 链接；或在 README / 应用内「支持作者」弹窗展示赞赏链接与二维码 |

> **收款小贴士**：
> - **爱发电**对国内个人开发者最省心、合规，直接支持微信/支付宝，还能设置「一杯美式 ¥15 / 一杯手冲 ¥30 / 随意赞赏」档位；
> - **Ko-fi** 0% 平台抽成（仅支付通道手续费），**Buy Me a Coffee** 体验友好，均支持通过 PayPal 提现；**GitHub Sponsors** 在 GitHub 生态转化率最高（需确认所在地区打款方式支持情况）。

### 3.3 应用内「关于」与温和赞赏入口（零打扰原则）

克制的赞赏入口反而转化率更高、口碑更好，遵循 **「用户主动点开才看到，绝不弹窗打断听歌」**：

1. **自定义暗色「关于」窗口（`AboutWindowController`）**
   - 替换 `MainMenuBuilder.swift` 里默认的 `orderFrontStandardAboutPanel`，保持与 `SettingsWindowController` 一致的深色视觉风格。
   - 展示内容：新应用图标、名称、版本号（`v1.0.0 (build)`）、一句话非官方免责声明、3 个按钮：
     - `GitHub`（打开开源仓库 / 提 Issue）
     - `开源许可`（内嵌查看 AutoEq 等第三方协议）
     - `请我喝杯咖啡 ☕`（跳转到你的赞赏页，或展开国内/海外双选项）
2. **主菜单栏（`MainMenuBuilder.swift`）**
   - 在应用菜单新增：
     - `关于 <AppName>` → 打开自定义关于窗口
     - `检查更新…`（如接入 Sparkle 2，否则跳转到 GitHub Releases 检查最新版）
     - `请作者喝杯咖啡…`（放在「关于」或「帮助」菜单下，低调不显眼）
3. **不做的事**
   - 不在启动时弹求赞赏窗、不在标题栏常驻显眼的讨赞按钮、不限制任何音频或 AI 功能。

---

## 4. Phase 2：构建、分发与升级管线（两档渐进方案）

为了降低起步门槛，可以把分发分成 **「阶段 A：零成本冷启动」** 和 **「阶段 B：正式公证 + 自动更新」** 两档，随时平滑升级：

### 4.1 通用工程化改造（两档共用，必做）

1. **版本号外置**
   - 根目录新增 `VERSION` 文件（如 `1.0.0`），构建号由环境变量 `BUILD_NUMBER` 或 git commit 数注入，替换 `scripts/bundle.sh` 写死的 `0.1.0` / `1`。
2. **Universal Binary（Apple Silicon + Intel 双架构）**
   - 修改 `scripts/bundle.sh` 支持 `--universal` 模式：分别构建 `arm64` 与 `x86_64` Release 二进制并用 `lipo -create` 合并（默认本机开发保持单架构以加快速度，CI 发布自动打 Universal Binary）。
3. **GitHub Actions 自动发布流水线（`.github/workflows/release.yml`）**
   - 推送 `v*.*.*` tag 自动触发 macOS Runner：
     1. 运行 `make test` + `jsc` 脚本校验；
     2. 构建 Universal `.app` + `--verify-resources` 自检 + 打包 `.dmg`；
     3. 自动生成 `.dmg` 的 `SHA256` 校验文件；
     4. 自动创建 GitHub Release 并上传安装包与更新日志。
4. **Homebrew Cask 分发（强烈推荐）**
   - 先建个人 Tap（`homebrew-tap` 仓库），用户一行命令即可安装与升级：
     ```bash
     brew install --cask <your-github-user>/tap/<app-slug>
     ```
   - Stars 和活跃安装量达到门槛后，可提 PR 合入官方 `homebrew-cask`，实现 `brew install --cask <app-slug>`。

### 4.2 阶段 A：\$0 零成本起步（暂不买 Apple 开发者账号）

- 使用现有 ad-hoc 签名打 Universal DMG 发布到 GitHub Releases。
- **需要注意的用户侧体验限制**：
  1. 未经 Apple 公证的应用首次打开会被 macOS Gatekeeper 拦截，需在 README 中给出清晰的一行命令指引：
     - 通过 Homebrew 安装：`brew install --cask --no-quarantine ...`
     - 或手动下载后执行：`xattr -dr com.apple.quarantine "/Applications/<AppName>.app"`
  2. 每次新版本覆盖安装后，因为 ad-hoc 签名 CDHash 变化，macOS 可能会让用户重新允许一次 Keychain 访问与「系统音频录制」权限。
- **适用时机**：项目刚开源冷启动、验证社区反响阶段，零固定支出。

### 4.3 阶段 B：正式公证 + 自动更新（推荐在收到社区反馈或赞赏后升级）

投入 **Apple Developer Program（\$99/年）** 后，一次性补齐完整商业级原生分发体验：

1. **Developer ID 正式签名 + Hardened Runtime + Notarization 公证**
   - 新增 `scripts/DirectDistribution.entitlements`（不启用 App Sandbox，确保 CoreAudio Process Tap 正常工作）。
   - `scripts/release.sh`（同时接入 GitHub Actions Secrets）完成：
     - 由内而外签名内嵌框架（如有 Sparkle）与主 `.app`（`codesign --force --options runtime --timestamp`）；
     - 打包并签名 `.dmg`；
     - `xcrun notarytool submit ... --wait` 自动公证 + `xcrun stapler staple` 装订票据；
     - `spctl -a -vvv` 验证 Gatekeeper 通过。
   - **直接收益**：任何用户双击 DMG 拖进 `/Applications` 即可零警告直接运行，且**后续版本升级不再丢失 Keychain（AI Key / 代理密码）与系统音频录制权限（TCC）**。
2. **Sparkle 2 自动更新**
   - 通过 `Package.swift` 可选接入 `sparkle-project/Sparkle`（2.x，EdDSA 签名校验）；
   - `appcast.xml` 直接托管在 GitHub Pages 或 GitHub Releases（\$0 托管费），CI 每次发 tag 自动用 `generate_appcast` 更新并签名；
   - 本地源码自编译（非正式签名环境）自动隐藏/回退为「前往 GitHub Releases 检查更新」，不影响开源贡献者本地调试。

---

## 5. 成本与运营清单

| 项目 | 阶段 A（零成本开源版） | 阶段 B（公证 + 自动更新完全体） |
| :--- | :--- | :--- |
| GitHub 托管 / Releases / Actions / Pages | \$0 | \$0 |
| 赞赏平台（GitHub Sponsors / Ko-fi / 爱发电） | \$0 固定费（仅极低通道费） | \$0 固定费 |
| Apple Developer Program（签名公证） | \$0（需 README 提示去隔离属性） | \$99 / 年 |
| 自定义域名（可选） | \$0（直接用 GitHub Pages） | ~\$10 / 年（可选） |

**推荐发布与传播节奏**：
1. 完善中英文 README（配一张主窗口 + 音频工作室实时频响曲线高清暗色截图、一张 AI 歌单对话试听动图，视觉辨识度极强）。
2. 发 v0.9 / v1.0 首个公开 Release 后，同步发帖分享到：
   - 国内：V2EX（`/go/macos`、`/go/share`）、少数派、即刻、小红书（主打「纯原生 Swift、无 Electron 内存占用、内置 Bose/AirPods AutoEq 耳机校准 + 25 套智能音效 + AI 歌单整理、完全免费开源」）。
   - 海外：Reddit（`r/macapps`、`r/YoutubeMusic`、`r/headphones`）、Hacker News（Show HN）。

---

## 6. 分阶段实施路线图

| 阶段 | 核心任务 | 预计耗时 | 验收标准 |
| :--- | :--- | :--- | :--- |
| **Phase 0：品牌与仓库卫生** | 确定新品牌名、重绘原创图标、抽离 `AppIdentity`、拆分双语文案、清理 Git 历史邮箱、补齐 `README`/`LICENSE`/`PRIVACY`/`THIRD_PARTY_LICENSES`/`.github/FUNDING.yml` | 1 天 | 全仓无旧品牌与个人硬编码残留；`make test` + `--verify-resources` 全通过 |
| **Phase 1：应用内体验收尾** | 新增自定义暗色「关于」窗口（含版本、免责声明、第三方开源许可、买杯咖啡入口）、补充菜单项、同步更新 `docs/TECHNICAL_DESIGN.md` | 0.5–1 天 | 中英文界面完整、链接可用、零弹窗打扰 |
| **Phase 2：自动化构建与分发** | `VERSION` 外置、`bundle.sh` 支持 Universal Binary、配置 `.github/workflows/release.yml` 自动出 DMG + SHA256、创建 Homebrew Tap | 1 天 | 打一个 `v1.0.0` tag 能自动产出可运行的 Universal DMG 与 Homebrew Cask |
| **Phase 3（可选升级）：公证与自动更新** | 接入 Apple Developer ID 签名、`notarytool` 公证、`stapler` 装订与 Sparkle 2 自动更新 | 1 天 | 另一台干净 Mac 双击 DMG 无 Gatekeeper 警告，且能原地自动升级 |

---

## 7. 决策确认表

1. **新品牌名 & Bundle ID**：✅ 已确定 **`Phon`** / **`io.github.chenlcme.phon`**
2. **开源协议**：✅ 已确定 **`GPL-3.0-or-later`**
3. **应用图标**：✅ 已确定 **方案 B（Phon Monogram：黑曜石底 + 铂银声柱 + 极光开放声环 + 监听青呼吸核）**
4. **赞赏渠道链接**（待填）：爱发电 / Buy Me a Coffee / Ko-fi / GitHub Sponsors（支持留空先隐藏，后续填链接即生效）
5. **首版分发档位**（待定）：先走 **阶段 A（\$0 零成本 GitHub Releases + Homebrew）**，还是直接接入 **阶段 B（Apple Developer ID 公证 + Sparkle 自动更新）**？
