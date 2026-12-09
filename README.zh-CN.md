# Phon

**纯粹、轻量的 macOS 原生声学 YouTube Music 桌面客户端。**

[English](README.md) | 简体中文

> **免责声明**：Phon 是一个独立的非官方开源项目，与 Google LLC 或 YouTube 无任何隶属、合作或授权关系。

---

## 核心特性

- **纯原生 macOS 体验（零 Electron 负担）**
  - 基于 Swift 6、SwiftUI、AppKit 与 `WKWebView` 构建，透明融合 `#030303` 极夜暗色标题栏，不魔改官方页面。
  - 纯 Dock 后台常驻（关闭主窗口仅隐藏不中断播放）、防 App Nap 后台卡顿、Dock 右键快捷控制，完整联动系统控制中心「播放中（Now Playing）」、媒体键与 AirPods。
- **双层原生音效工作室（CoreAudio Process Tap DSP）**
  - **第一层 · 耳机声学校准**：Parametric EQ（`PK` / `LSC` / `HSC` + 防削波前置衰减），内置 18+ 主流耳机 AutoEq 曲线（Bose QC45/Ultra、AirPods Pro/Max、Sony XM4/XM5、Sennheiser HD 600/650 等），支持导入标准 Equalizer APO `.txt`，并按当前 CoreAudio 输出设备自动记忆与切换校准。
  - **第二层 · 智能音效与风格均衡**：25 套曲风预设（每首歌锁定单一预设）、10 段图形均衡器、声场宽度、动态响度均衡、安全软限幅、实时频响曲线与 FFT 频谱。
  - **贴心听歌保护**：耳机断开切回 Mac 外放时自动暂停防公放；睡眠定时支持最后 15 秒平滑淡出或播完本曲自动暂停。
- **对话式 AI 歌单维护助手（`⌘K`）**
  - 自带 API Key（支持 OpenAI Responses 与 Claude 兼容协议，支持本地 Ollama / LM Studio）。
  - 对话内直搜 YouTube Music 实库、点击直连主播放器试听（完整经过音效工作室）、一键加单，以及批量去重/清理/重排的可视化 Diff 确认卡。
- **独立网络代理与断网恢复**
  - 默认跟随系统代理 / TUN，也支持为应用单独配置 HTTP / SOCKS5 代理（基于 macOS 原生 `WKWebsiteDataStore.proxyConfigurations`），休眠唤醒或切节点后自动恢复。

---

## 系统要求

- **macOS 14.0+**（推荐 **macOS 14.2+** 以启用原生 CoreAudio Process Tap 音效工作室）
- Apple Silicon (`arm64`) 或 Intel (`x86_64`)

---

## 安装方式

### 从 GitHub Releases 下载

1. 前往 [Releases](https://github.com/chenlcme/phon/releases) 下载最新 `Phon-*.dmg`。
2. 将 **Phon.app** 拖入 `/Applications`。
3. 若下载的是未经过 Apple 公证的开源免费版本，首次打开前在终端执行一次去除隔离属性即可：
   ```bash
   xattr -dr com.apple.quarantine "/Applications/Phon.app"
   ```

### 音效工作室权限说明

在 macOS 14.2+ 上，Phon 通过系统原生的 **CoreAudio Process Tap** 仅采集并处理自身播放的音频。首次开启音效工作室时，请在 **系统设置 → 隐私与安全性 → 屏幕与系统音频录制** 中允许 Phon 权限。

---

## 从源码构建

仅需安装 Swift 6 Command Line Tools（无需打开 Xcode 工程）：

```bash
# 编译 Debug
make build

# 运行全部单元测试
make test

# 构建当前架构 dist/Phon.app
make app

# 构建双架构通用版（arm64 + x86_64）dist/Phon.app 与 dist/Phon.dmg
make dmg-universal
```

---

## 隐私说明

Phon **不收集任何统计、埋点或用户行为数据**。代理密码与 AI API 密钥仅保存在本机 macOS 钥匙串中。详情请参阅 [PRIVACY.md](PRIVACY.md)。

---

## 支持 Phon

Phon 完全免费开源，无功能付费墙、无广告、无打扰。如果 Phon 让你的 macOS 听歌体验更好，欢迎给仓库点个 Star，或按需请作者喝杯咖啡（赞赏渠道链接配置位已预留在 `.github/FUNDING.yml` 与 `AppIdentity` 中）。

---

## 开源协议

本项目基于 **GNU General Public License v3.0 or later (GPL-3.0-or-later)** 开源，详见 [LICENSE](LICENSE)。

第三方开源许可声明（含内置 AutoEq 耳机数据的 MIT 协议）详见 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)。
