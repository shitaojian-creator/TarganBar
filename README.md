<div align="center">
  <img src="docs/images/app-icon.png" width="96" height="96" alt="TarganBar Icon" />
  <h1>TarganBar</h1>
  <p>原生 macOS 顶部刘海效率工具与轻量 Windows 鼠标平滑增强器</p>
  <p>
    <a href="https://github.com/shitaojian-creator/TarganBar/releases/latest"><img src="https://img.shields.io/github/v/release/shitaojian-creator/TarganBar?label=Release" alt="Release" /></a>
    <a href="https://github.com/shitaojian-creator/TarganBar/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/shitaojian-creator/TarganBar/ci.yml?branch=main&label=macOS%20CI" alt="CI" /></a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-black?logo=apple" alt="macOS 14.0+" />
    <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white" alt="Swift 5.9+" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" /></a>
  </p>
  <p><strong>简体中文</strong> | <a href="README_EN.md">English</a></p>
</div>

<br />

<div align="center">
  <img src="docs/images/preview-notch.png" alt="TarganBar 主岛与收起态实时活动" width="100%" />
</div>

---

## 这是什么

**TarganBar** 将 MacBook 顶部物理刘海（及外接显示器顶部额头）转化为轻量、零干扰的桌面效率中枢，同时内置低功耗的 Windows 鼠标滚轮方向还原与平滑阻尼引擎——只需运行一个原生应用，即可取代多个常驻后台小工具。

- **平时隐形，用时即开**：无缝贴合 MacBook 物理刘海，外接显示器支持超薄隐藏；鼠标轻扫顶部即可展开。
- **单应用极简占用**：纯 Swift / AppKit / SwiftUI 原生实现，Apple Silicon 实测常驻内存约 **20 MB**，闲置时零子进程与零轮询唤醒。
- **完全本地运行**：剪贴板历史、进程监控、局域网快传与鼠标事件处理全部在本机完成，不联网上传任何数据。

---

## 核心功能

| 模块 | 说明 |
| :--- | :--- |
| **物理刘海与实时活动** | 收起态支持媒体封面与声波、相机/麦克风隐私指示点、蓝牙耳机电量弹窗、电源插拔充电提示。 |
| **主岛媒体与音量胶囊** | 42:58 黄金比例左侧音乐卡片，支持封面光晕、进度拖拽与输出设备直达；点击喇叭弹出紧凑音量条，鼠标移出自动收起。 |
| **隔空传送与局域网快传** | 拖入文件到顶部即可暂存，支持原生 AirDrop 投送、拖出复用，以及按需开启的局域网扫码下载页面（关闭即释放端口）。 |
| **粘贴板历史** | 自动收录文本、链接、代码与图片缩略图（自动过滤密码管理器敏感项），支持 `⇧⌘V` 一键呼出搜索并回车自动粘贴。 |
| **系统与软件实时监控** | 基于 Darwin `libproc` 与 Mach / IOKit 原生采样，查看 CPU、内存、GPU、网络、磁盘曲线及各应用实时内存（MB）/ CPU 占用并支持一键退出。 |
| **内置快捷终端** | `⌃\`` 秒开原生 zsh 终端，未打开时不创建任何 PTY 子进程，关闭即释放会话。 |
| **Windows 鼠标与侧键映射** | 仅对外接鼠标反转滚轮方向与启用 120Hz 平滑阻尼滚动（Mac 触控板、远程桌面与游戏自动直通），支持自定义捕获与多组侧键快捷操作。 |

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
| 鼠标前进 / 后退 / 中键 | 可在设置中自定义为复制、粘贴、后退、前进、关闭窗口或调度中心等 |

---

## 下载安装

前往 [Releases 页面](https://github.com/shitaojian-creator/TarganBar/releases/latest) 下载预编译安装包：

- `TarganBar-1.0.0-arm64.dmg` — 打开镜像后将 `TarganBar.app` 拖入「应用程序」文件夹（推荐）
- `TarganBar-1.0.0-arm64.zip` — 解压后直接拖入「应用程序」文件夹

> **首次打开说明**：由于开源版本未经过 Apple 公证，如系统提示“无法验证开发者”，在终端执行一次以下命令即可正常打开：
> ```bash
> xattr -cr /Applications/TarganBar.app
> ```

---

## 系统要求与构建

- **系统要求**：macOS 14.0（Sonoma）或更高版本（推荐 Apple Silicon）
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
