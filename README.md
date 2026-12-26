<div align="center">
  <img src="docs/images/app-icon.png" width="88" height="88" alt="TarganBar Icon" />
  <h1>TarganBar</h1>
  <p>纯 Swift 原生 macOS 刘海 / 悬浮岛效率工具与 Windows 外接鼠标增强器</p>
  <p>
    <a href="https://github.com/shitaojian-creator/TarganBar/releases/latest"><img src="https://img.shields.io/github/v/release/shitaojian-creator/TarganBar?label=Release" alt="Release" /></a>
    <a href="https://github.com/shitaojian-creator/TarganBar/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/shitaojian-creator/TarganBar/ci.yml?branch=main&label=macOS%20CI" alt="CI" /></a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B%20Universal-black?logo=apple" alt="macOS 14.0+ Universal" />
    <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white" alt="Swift 5.9+" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" /></a>
  </p>
  <p><strong>简体中文</strong> | <a href="README_EN.md">English</a></p>
</div>

<br />

<div align="center">
  <img src="docs/images/preview-notch.png" alt="TarganBar 主岛展开与外接屏悬浮胶囊岛" width="100%" />
</div>

---

**TarganBar** 将 macOS 日常高频工具收进一个原生 Swift 应用中：支持 14/16 寸 MacBook 物理刘海自动贴合与外接屏悬浮胶囊岛，集成媒体控制、隔空传送、剪贴板历史、系统监控、快捷终端与外接鼠标滚轮/侧键增强，无任何云端上传或遥测。

## 核心功能

| 模块 | 说明 |
| :--- | :--- |
| **物理刘海与悬浮胶囊岛** | 14"/16" 内置屏自动识别物理刘海贴合；外接显示器默认悬浮胶囊岛（不贴顶，可调距顶 6~48 pt），也支持贴顶超薄/完全隐形。 |
| **媒体控制与内嵌音量条** | 兼容 Apple Music、网易云音乐、Spotify 与浏览器视频播放（自动过滤 UU 远程、ToDesk 等远程桌面声源）；点击喇叭在标题正下方切换满宽音量条，零重叠。 |
| **隔空传送与局域网快传** | 拖入文件到顶部即可暂存，支持系统 AirDrop、拖出复用，以及按需开启的局域网扫码下载（关闭即释放端口）。 |
| **粘贴板历史** | 收录文本、链接、代码与图片缩略图（自动跳过密码管理器敏感项），支持 `⇧⌘V` 一键搜索并回车自动粘贴。 |
| **系统与软件监控** | 查看 CPU、内存、GPU、网络、磁盘曲线及各应用实时内存/CPU 占用排行，收起灵动岛后自动暂停采样。 |
| **快捷终端与 Windows 鼠标** | `⌃\`` 呼出懒加载原生 zsh 终端（闲置自动回收）；仅对外接鼠标反转滚轮方向、平滑滚动及自定义侧键快捷键（触控板与远程桌面自动直通）。 |

<br />

<div align="center">
  <img src="docs/images/preview-monitor-settings.png" alt="灵动岛独立设置页与系统监控" width="100%" />
</div>

---

## 下载安装

### 方式一：一行命令直装（推荐，下载即用）

自动下载通用版（Apple Silicon + Intel）、校验 SHA-256、清除 macOS 隔离属性并安装启动：

```bash
curl -fsSL https://raw.githubusercontent.com/shitaojian-creator/TarganBar/main/install.sh | bash
```

### 方式二：手动下载安装包

前往 [Releases 页面](https://github.com/shitaojian-creator/TarganBar/releases/latest) 下载：

- `TarganBar-1.0.0-universal.dmg`（4.0 MB，推荐）— 打开后将 `TarganBar.app` 拖入 `Applications`
- `TarganBar-1.0.0-universal.zip`（3.5 MB）— 解压后移入「应用程序」文件夹

> 如从浏览器手动下载后提示“已损坏”或“无法验证开发者”，在终端执行一次以下命令解除隔离标记即可：
> ```bash
> xattr -cr /Applications/TarganBar.app && open -a /Applications/TarganBar.app
> ```

---

## 资源占用说明（实测范围）

- **安装包体积**：Universal DMG `4.0 MB` / ZIP `3.5 MB`（`arm64 + x86_64` 双架构）。
- **物理内存占用**：
  - 冷启动静置收起：**`25 ~ 45 MB`**
  - 日常多模块使用（剪贴板图片、媒体封面、设置窗口等）：**`40 ~ 100 MB`**
  - 开启内置终端或外接高分屏多面板高频交互峰值：**`100 ~ 150 MB`**
  - 关闭设置窗口、收起灵动岛及终端闲置 `120s` 后会自动释放缓冲与窗口资源。
- **CPU 与进程**：闲置状态下后台子进程为 **`0`**，CPU 占用接近 **`0%`**。

---

## 快捷键与源码构建

- **全局快捷键**：`⌥ Space` 展开/收起、`⇧ ⌘ V` 粘贴板搜索、`⌃ \`` 快捷终端。
- **辅助功能权限**：外接鼠标滚轮、侧键映射与自动粘贴需在「系统设置 -> 隐私与安全性 -> 辅助功能」勾选 `TarganBar`。

```bash
git clone https://github.com/shitaojian-creator/TarganBar.git
cd TarganBar
swift test
./scripts/build_app.sh
```

基于 [MIT License](LICENSE) 开源，内置第三方组件 [SwiftTerm](Vendor/SwiftTerm/LICENSE) 与 [NotchKit](Vendor/NotchKit/LICENSE) 均遵循 MIT 协议。
