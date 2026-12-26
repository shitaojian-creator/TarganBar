<div align="center">
  <img src="docs/images/app-icon.png" width="96" height="96" alt="TarganBar Icon" />
  <h1>TarganBar</h1>
  <p>Pure Swift macOS notch utility hub &amp; low-power Windows smooth mouse engine</p>
  <p>
    <a href="https://github.com/shitaojian-creator/TarganBar/releases/latest"><img src="https://img.shields.io/github/v/release/shitaojian-creator/TarganBar?label=Release" alt="Release" /></a>
    <a href="https://github.com/shitaojian-creator/TarganBar/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/shitaojian-creator/TarganBar/ci.yml?branch=main&label=macOS%20CI" alt="CI" /></a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-black?logo=apple" alt="macOS 14.0+" />
    <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white" alt="Swift 5.9+" />
    <img src="https://img.shields.io/badge/Footprint-~20%20MB-30D158" alt="Memory ~20 MB" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" /></a>
  </p>
  <p><a href="README.md">简体中文</a> | <strong>English</strong></p>
</div>

<br />

<div align="center">
  <img src="docs/images/preview-notch.png" alt="TarganBar Notch Dashboard & Live Activities" width="100%" />
</div>

---

## Why TarganBar

On macOS, achieving a smooth everyday workflow often means running 3–4 separate background utilities (a notch enhancer, a clipboard manager, a system monitor, and a mouse wheel reverser). That clutters your menu bar and burns hundreds of megabytes of RAM plus constant background wakeups.

**TarganBar** consolidates all of those essentials into **one 3.9 MB native app** with minimal footprint:

- **Invisible Until Needed**: Blends seamlessly with the MacBook physical notch and supports an ultra-slim stealth strip on external displays.
- **Measured Low Footprint** (Apple Silicon / macOS 14+):
  - App Bundle Size: **`3.9 MB`** (Release `-O` + `-dead_strip`)
  - Resident Physical Footprint: **`~20 MB`** (`20.4 MB – 21.0 MB` via `vmmap --summary`)
  - Idle Child Processes: **`0`**
  - Idle CPU Usage: **~`0%`**
- **100% Local & Private**: No accounts, no telemetry, no cloud sync. Everything runs strictly on your Mac.

---

## How the ~20 MB Footprint Is Achieved

| Technique | Implementation | Result |
| :--- | :--- | :--- |
| **Pure Native Stack** | 100% Swift, AppKit & SwiftUI | Zero Electron / Chromium / Node runtime overhead |
| **On-Demand 120Hz `CVDisplayLink`** | Smooth scroll damping activates only during wheel events and halts immediately at rest | **0%** frame-timer wakeups while idle |
| **Zero-Subprocess System Monitor** | Reads directly from Darwin `libproc`, `Mach`, and `IOKit` APIs without spawning `top` or `ps` | Auto-pauses sampling when the notch collapses |
| **Event-Driven Live Activities** | System callbacks for Camera (`CoreMediaIO`), Mic (`CoreAudio`), Bluetooth (`IOBluetooth`), and Power (`IOKit.ps`) | No polling loops in the background |
| **Lazy Terminal & On-Demand LAN Server** | No zsh PTY process until you open Terminal; `Network.framework` listener stops immediately when closed | Zero idle sockets or shell processes |
| **Bounded Media & Image Caches** | Clipboard images downsample to 512px PNG; QuickLook thumbnails capped at 24 entries | No long-running memory creep |

### Comparison

| Metric | TarganBar (All-in-One) | 4 Separate Utilities | Electron Desktop Apps |
| :--- | :--- | :--- | :--- |
| **Bundle Size** | **`3.9 MB`** | 60 – 150 MB combined | 150 – 300+ MB |
| **Physical RAM Footprint** | **`~20 MB`** | 150 – 400 MB combined | 250 – 600+ MB |
| **Idle Child Processes** | **`0`** | 3 – 6 background daemons | Multiple helper renderers |
| **License** | **MIT Open Source** | Closed or mixed GPL | Closed / Subscription |

---

## Features

| Module | Highlights |
| :--- | :--- |
| **Notch & Live Activities** | Collapsed wing indicators for Now Playing artwork/waveform, camera/mic privacy dots, Bluetooth battery HUD, and power adapter notifications. |
| **Now Playing & Volume Pill** | Asymmetric 42:58 music card with ambient artwork blur, scrubber, output device switcher, and an auto-dismissing (`0.45s` on hover exit) floating volume capsule. |
| **AirDrop & LAN Quick Share** | Drag files to the top notch to stage, send via native AirDrop, drag back out, or spin up an on-demand LAN QR download server. |
| **Clipboard History** | Captures text, links, code snippets, and image thumbnails (ignoring concealed password entries) with `⇧⌘V` instant search and Enter-to-paste. |
| **System & App Monitor** | Native Darwin `libproc` + Mach/IOKit sampling for CPU, Memory, GPU, Network, Disk sparklines, and per-app memory/CPU ranking with one-click quit. |
| **Embedded Terminal** | `⌃\`` toggles a lazy-loaded native zsh terminal powered by SwiftTerm; releasing the session leaves zero PTY processes behind. |
| **Windows Mouse & Side Buttons** | Reverses external mouse scroll direction with smooth exponential damping (Trackpad, games & Remote Desktop clients automatically bypassed), plus customizable side-button shortcuts. |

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

## Download & Install

### Option 1: One-Line Installer (Recommended, Zero Gatekeeper Prompts)

Automatically downloads the Universal build (Apple Silicon + Intel), verifies SHA-256, removes the macOS quarantine attribute, installs to `/Applications`, and launches TarganBar:

```bash
curl -fsSL https://raw.githubusercontent.com/shitaojian-creator/TarganBar/main/install.sh | bash
```

### Option 2: Manual Download

Download the Universal macOS package (Apple Silicon + Intel) from [Releases](https://github.com/shitaojian-creator/TarganBar/releases/latest):

- `TarganBar-1.0.0-universal.dmg` — Open and drag `TarganBar.app` into `Applications`
- `TarganBar-1.0.0-universal.zip` — Extract and move `TarganBar.app` into `Applications`

> **Gatekeeper Notice**: Because open-source builds are ad-hoc signed without paid Apple Developer notarization, macOS may show *"TarganBar is damaged and can't be opened"* when downloaded via a web browser. Run this once to clear the quarantine flag:
> ```bash
> xattr -cr /Applications/TarganBar.app && open -a /Applications/TarganBar.app
> ```

---

## Requirements & Build

- **macOS**: 14.0 (Sonoma) or later (Universal: Apple Silicon & Intel)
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
