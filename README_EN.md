<div align="center">
  <img src="docs/images/app-icon.png" width="96" height="96" alt="TarganBar Icon" />
  <h1>TarganBar</h1>
  <p>Lightweight native macOS notch utility bar &amp; Windows-style smooth mouse engine</p>
  <p>
    <a href="https://github.com/shitaojian-creator/TarganBar/releases/latest"><img src="https://img.shields.io/github/v/release/shitaojian-creator/TarganBar?label=Release" alt="Release" /></a>
    <a href="https://github.com/shitaojian-creator/TarganBar/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/shitaojian-creator/TarganBar/ci.yml?branch=main&label=macOS%20CI" alt="CI" /></a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-black?logo=apple" alt="macOS 14.0+" />
    <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white" alt="Swift 5.9+" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" /></a>
  </p>
  <p><a href="README.md">简体中文</a> | <strong>English</strong></p>
</div>

<br />

<div align="center">
  <img src="docs/images/preview-notch.png" alt="TarganBar Notch Dashboard & Live Activities" width="100%" />
</div>

---

## Overview

**TarganBar** turns the MacBook physical notch (and external display top bezel) into a clean, zero-distraction productivity hub while integrating a low-power Windows-style mouse wheel reverser and 120Hz smooth-scroll engine into a single native macOS app.

- **Stealth by Default**: Blends seamlessly with the MacBook notch and supports ultra-slim stealth mode on external monitors.
- **Native Low Footprint**: Built in pure Swift / AppKit / SwiftUI (~20 MB typical physical memory footprint on Apple Silicon, zero background child processes when idle).
- **100% Local**: All clipboard history, process stats, LAN file sharing, and mouse event processing stay strictly on your machine.

---

## Features

| Module | Highlights |
| :--- | :--- |
| **Notch & Live Activities** | Collapsed wing indicators for Now Playing artwork/waveform, camera/mic privacy dots, Bluetooth battery HUD, and power adapter notifications. |
| **Now Playing & Volume Pill** | Asymmetric 42:58 music card with ambient artwork blur, scrubber, output device switcher, and an auto-dismissing floating volume capsule. |
| **AirDrop & LAN Quick Share** | Drag files to the top notch to stage, send via native AirDrop, drag back out, or spin up an on-demand LAN QR download server. |
| **Clipboard History** | Captures text, links, code snippets, and image thumbnails (ignoring concealed password entries) with `⇧⌘V` instant search and Enter-to-paste. |
| **System & App Monitor** | Native Darwin `libproc` + Mach/IOKit sampling for CPU, Memory, GPU, Network, Disk sparklines, and per-app memory/CPU ranking. |
| **Embedded Terminal** | `⌃\`` toggles a lazy-loaded native zsh terminal powered by SwiftTerm; releasing the session leaves zero PTY processes behind. |
| **Windows Mouse & Side Buttons** | Reverses external mouse scroll direction with smooth exponential damping (Trackpad, Remote Desktop & games automatically bypassed), plus customizable side-button shortcuts. |

<br />

<div align="center">
  <img src="docs/images/preview-monitor-settings.png" alt="System Monitor & Native Settings" width="100%" />
</div>

---

## Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌥ Space` | Toggle TarganBar |
| `⇧ ⌘ V` | Open Clipboard history & focus search (press Enter to paste top match) |
| `⌃ \`` | Toggle embedded Terminal |
| Mouse Back / Forward / Middle | Customizable in Settings (Copy, Paste, Back, Forward, Close Tab, Mission Control, Spaces) |

---

## Download

Download the pre-built Apple Silicon app from [Releases](https://github.com/shitaojian-creator/TarganBar/releases/latest):

- `TarganBar-1.0.0-arm64.dmg` — Open and drag `TarganBar.app` into `Applications` (recommended)
- `TarganBar-1.0.0-arm64.zip` — Extract and move `TarganBar.app` into `Applications`

> **First Launch**: Since open-source builds are ad-hoc signed without Apple notarization, run the following command once if Gatekeeper blocks launch:
> ```bash
> xattr -cr /Applications/TarganBar.app
> ```

---

## Requirements & Build

- **macOS**: 14.0 (Sonoma) or later
- **Toolchain**: Xcode 15+ / Swift 5.9+

```bash
git clone https://github.com/shitaojian-creator/TarganBar.git
cd TarganBar

# Run unit tests
swift test

# Build Release bundle, sign, and install to /Applications/TarganBar.app
./scripts/build_app.sh
```

> **Permissions**: Windows wheel reversal, mouse button shortcuts, and auto-paste require macOS **Accessibility** permission (`System Settings -> Privacy & Security -> Accessibility -> TarganBar`).

---

## License

Released under the [MIT License](LICENSE).

Third-party open-source notices:
- [SwiftTerm](Vendor/SwiftTerm/LICENSE) — MIT License
- [NotchKit](Vendor/NotchKit/LICENSE) — MIT License
