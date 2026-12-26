<div align="center">
  <img src="docs/images/app-icon.png" width="96" height="96" alt="TarganBar Icon" />
  <h1>TarganBar</h1>
  <p>纯 Swift 原生 macOS 顶部刘海效率中枢与低功耗 Windows 鼠标增强器</p>
  <p>
    <a href="https://github.com/shitaojian-creator/TarganBar/releases/latest"><img src="https://img.shields.io/github/v/release/shitaojian-creator/TarganBar?label=Release" alt="Release" /></a>
    <a href="https://github.com/shitaojian-creator/TarganBar/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/shitaojian-creator/TarganBar/ci.yml?branch=main&label=macOS%20CI" alt="CI" /></a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-black?logo=apple" alt="macOS 14.0+" />
    <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white" alt="Swift 5.9+" />
    <img src="https://img.shields.io/badge/Footprint-~20%20MB-30D158" alt="Memory ~20 MB" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" /></a>
  </p>
  <p><strong>简体中文</strong> | <a href="README_EN.md">English</a></p>
</div>

<br />

<div align="center">
  <img src="docs/images/preview-notch.png" alt="TarganBar 主岛与收起态实时活动" width="100%" />
</div>

---

## 为什么选择 TarganBar

在 macOS 上为了补齐高频小体验，往往要同时装上「刘海工具 + 剪贴板历史 + 系统监控 + 外接鼠标滚轮反转」三四个常驻软件：不仅顶部菜单栏被图标塞满，多个后台进程加起来还要吃掉几百 MB 内存和持续的电池唤醒。

**TarganBar** 把日常真正高频的 7 件事放进**同一个 3.9 MB 原生应用**里，克制、隐形、几乎不占资源：

- **平时隐形，用时即开**：无缝融合 MacBook 物理刘海，外接显示器支持超薄隐形模式；鼠标轻扫顶部即可展开，移开即收起，不遮挡菜单栏和窗口。
- **单应用实测极低占用**（Apple Silicon / macOS 14+ 实测）：
  - 安装包体积：**`3.9 MB`**（Release `-O` + `-dead_strip`）
  - 常驻物理内存足迹：**`~20 MB`**（`vmmap --summary` 实测 `20.4 MB ~ 21.0 MB`）
  - 闲置后台子进程：**`0`**
  - 闲置 CPU 占用：**接近 `0%`**
- **100% 本地运行**：剪贴板历史、进程监控、局域网快传与鼠标拦截全部在本机完成，无任何遥测、账号登录或云端上传。

---

## 为什么能做到 ~20 MB 极低占用

TarganBar 从架构第一天就把「不浪费一次 CPU 唤醒」作为硬约束：

| 机制 | 实现方式 | 实际收益 |
| :--- | :--- | :--- |
| **纯原生无 Web 壳** | 100% Swift + AppKit + SwiftUI 原生编译 | 无 Electron / Chromium / Node 运行时内存开销 |
| **按需 120Hz `CVDisplayLink` 鼠标引擎** | 仅在检测到外接鼠标滚轮事件时启动帧同步，滚动停止立即挂起 | 静止状态下 **0%** 帧率定时器唤醒 |
| **零子进程系统监控** | 直接调用 Darwin `libproc`、`Mach` 与 `IOKit` 内核接口，不 `fork/exec` `top`/`ps` 等外部命令 | 收起灵动岛即停止采样，无额外进程开销 |
| **全硬件事件驱动实时活动** | 相机 (`CoreMediaIO`)、麦克风 (`CoreAudio`)、蓝牙 (`IOBluetooth`)、电源插拔 (`IOKit.ps`) 全部使用系统回调 | 彻底告别高频轮询定时器 |
| **懒加载终端与按需网络端口** | 终端页未打开时不拉起 zsh PTY；局域网快传仅在点击开启时启动 `Network.framework` 监听 | 平时零终端进程、零监听端口残留 |
| **有界图像与缩略图缓存** | 剪贴板图片自动下采样至 512px PNG，QuickLook 缩略图严格限制上限为 24 项 | 长期挂在后台也不会出现内存缓慢膨胀 |

### 与传统方案对比

| 维度 | TarganBar（单应用） | 多个独立小工具拼装 | Electron / Web 壳桌面工具 |
| :--- | :--- | :--- | :--- |
| **安装包体积** | **`3.9 MB`** | 60 ~ 150 MB 合计 | 150 ~ 300+ MB |
| **常驻物理内存** | **`~20 MB`** | 150 ~ 400 MB 合计 | 250 ~ 600+ MB |
| **闲置后台子进程** | **`0`** | 3 ~ 6 个独立常驻进程 | 多个 Helper / Renderer 进程 |
| **菜单栏整洁度** | 可完全隐藏，仅靠顶部额头交互 | 菜单栏图标拥挤 | 独立托盘 + 独立弹窗 |
| **开源与商用协议** | **MIT 开源**（依赖同样为 MIT） | 闭源或混杂 GPL | 闭源或商业订阅 |

---

## 核心功能一览

| 模块 | 能力说明 |
| :--- | :--- |
| **物理刘海与实时活动** | 收起态支持媒体封面与声波、相机/麦克风隐私指示点、蓝牙耳机电量弹窗、电源插拔充电提示。 |
| **主岛媒体与音量胶囊** | 42:58 黄金比例左侧音乐卡片，支持封面模糊光晕、进度拖拽与输出设备直达；点击喇叭弹出紧凑音量条，鼠标移出 `0.45s` 自动收起。 |
| **隔空传送与局域网快传** | 拖入文件到顶部即可暂存，支持原生 AirDrop 投送、拖出复用，以及按需开启的局域网扫码下载页面（关闭即释放端口）。 |
| **粘贴板历史** | 自动收录文本、链接、代码与图片缩略图（自动过滤密码管理器敏感项），支持 `⇧⌘V` 一键呼出搜索并回车自动粘贴。 |
| **系统与软件实时监控** | 查看 CPU、内存、GPU、网络、磁盘曲线，点击卡片按内存（MB）或 CPU% 查看各应用实时占用并支持一键退出。 |
| **内置快捷终端** | `⌃\`` 秒开原生 zsh 终端，未打开时不创建任何 PTY 子进程，关闭即释放会话。 |
| **Windows 鼠标与侧键映射** | 仅对外接鼠标反转滚轮方向与启用平滑阻尼滚动（Mac 触控板、Steam/游戏及向日葵/ToDesk/Parsec 等远程桌面自动直通），支持捕获与自定义多组侧键快捷操作。 |

<br />

<div align="center">
  <img src="docs/images/preview-monitor-settings.png" alt="系统监控与原生设置窗口" width="100%" />
</div>

---

## 快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌥ Space` | 展开 / 收起 TarganBar |
| `⇧ ⌘ V` | 打开粘贴板并自动聚焦搜索框（回车粘贴首条） |
| `⌃ \`` | 切换内置终端 |
| 鼠标前进 / 后退 / 中键 | 可在设置中自定义为复制、粘贴、后退、前进、关闭窗口、调度中心或左右切换桌面空间 |

---

## 下载安装

### 方式一：一行命令直装（推荐，下载即用）

无需手动处理 macOS 隔离弹窗，自动下载通用版（Apple Silicon + Intel）、校验 SHA-256、安装到 `/Applications` 并直接启动：

```bash
curl -fsSL https://raw.githubusercontent.com/shitaojian-creator/TarganBar/main/install.sh | bash
```

### 方式二：手动下载安装包

前往 [Releases 页面](https://github.com/shitaojian-creator/TarganBar/releases/latest) 下载预编译通用包（同时支持 Apple Silicon M1~M4 与 Intel Mac）：

- `TarganBar-1.0.0-universal.dmg` — 打开镜像后将 `TarganBar.app` 拖入右侧 `Applications` 文件夹
- `TarganBar-1.0.0-universal.zip` — 解压后直接移入「应用程序」文件夹

> **为什么手动下载可能提示“已损坏”？**
> 开源免费发行版未使用付费（\$99/年）Apple Developer ID 公证，从浏览器下载的文件会被 macOS 加上 `com.apple.quarantine` 隔离属性。若双击提示“已损坏”或“无法验证开发者”，在终端执行一次以下命令即可正常打开：
> ```bash
> xattr -cr /Applications/TarganBar.app && open -a /Applications/TarganBar.app
> ```

---

## 系统要求与源码构建

- **系统要求**：macOS 14.0（Sonoma）或更高版本（Apple Silicon 与 Intel 通用）
- **构建环境**：Xcode 15+ / Swift 5.9+

```bash
# 克隆仓库
git clone https://github.com/shitaojian-creator/TarganBar.git
cd TarganBar

# 运行单元测试
swift test

# 编译 Release 版本并打包签名安装至 /Applications/TarganBar.app
./scripts/build_app.sh
```

> **权限说明**：`还原 Windows 滚轮方向`、`鼠标侧键映射` 与 `粘贴板自动粘贴` 依赖 macOS「辅助功能」权限，首次启用时在「系统设置 -> 隐私与安全性 -> 辅助功能」中勾选 `TarganBar` 即可。

---

## 项目结构

```text
TarganBar/
├── Package.swift
├── Resources/                  # Info.plist、图标与 entitlements
├── Sources/TarganBar/
│   ├── TarganBarApp.swift      # 应用生命周期、菜单栏与低功耗状态同步
│   ├── Core/                   # 悬浮面板控制器、全局快捷键、设置持久化
│   ├── Engines/                # 媒体、音量蓝牙、剪贴板、系统监控、鼠标引擎、终端、AirDrop
│   └── UI/                     # 刘海主壳、子功能页、共享组件与原生设置窗口
├── Tests/TarganBarTests/       # XCTest 单元测试套件
├── Vendor/                     # MIT 开源依赖（SwiftTerm、NotchKit）
└── scripts/build_app.sh        # Release 编译、MIT 声明打包与签名安装脚本
```

---

## 开源许可

本项目采用 [MIT License](LICENSE) 开源。

第三方开源组件声明：
- [SwiftTerm](Vendor/SwiftTerm/LICENSE) — MIT License
- [NotchKit](Vendor/NotchKit/LICENSE) — MIT License
