<div align="center">
  <img src="docs/images/app-icon.png" width="88" height="88" alt="TarganBar Icon" />
  <h1>TarganBar</h1>
  <p>Pure Swift macOS notch / floating island utility hub &amp; Windows mouse wheel enhancer</p>
  <p>
    <a href="https://github.com/shitaojian-creator/TarganBar/releases/latest"><img src="https://img.shields.io/github/v/release/shitaojian-creator/TarganBar?label=Release" alt="Release" /></a>
    <a href="https://github.com/shitaojian-creator/TarganBar/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/shitaojian-creator/TarganBar/ci.yml?branch=main&label=macOS%20CI" alt="CI" /></a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B%20Universal-black?logo=apple" alt="macOS 14.0+ Universal" />
    <img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white" alt="Swift 5.9+" />
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="MIT License" /></a>
  </p>
  <p><a href="README.md">简体中文</a> | <strong>English</strong></p>
</div>

<br />

<div align="center">
  <img src="docs/images/preview-notch.png" alt="TarganBar Expanded Dashboard & External Floating Pill" width="100%" />
</div>

---

**TarganBar** brings everyday macOS utilities into a single native Swift app: adaptive 14"/16" MacBook notch integration, an un-docked floating pill for external displays, media & inline volume control, AirDrop staging, clipboard history, system monitoring, a lazy-loaded terminal, and Windows-style mouse wheel & side-button customization—100% local with zero telemetry.

## Features

| Module | Highlights |
| :--- | :--- |
| **Notch & Floating Pill** | Auto-fits 14" and 16" MacBook Pro physical notches; defaults to a floating capsule below the menu bar on external displays (adjustable 6–48 pt top offset, or switchable to slim/hidden edge). |
| **Media & Inline Volume Bar** | Works with Apple Music, Spotify, NetEase Cloud Music, and browser video players while filtering out remote desktop audio (UU Remote, ToDesk, Parsec); clicking speaker swaps the scrubber slot into a full-width volume bar with zero overlap. |
| **AirDrop & LAN Quick Share** | Drag files to stage at the top, share via AirDrop, drag back out, or spin up an on-demand LAN QR download server. |
| **Clipboard History** | Captures text, links, code, and downsampled image thumbnails (skipping password managers) with `⇧⌘V` instant search and Enter-to-paste. |
| **System & App Monitor** | Live CPU, Memory, GPU, Network, Disk metrics and per-app RAM/CPU list; pauses sampling automatically when collapsed. |
| **Terminal & Windows Mouse** | `⌃\`` toggles a lazy zsh terminal (reclaimed after 120s idle); reverses and smooths external mouse scrolling with custom side-button shortcuts while leaving trackpads and remote desktop apps untouched. |

<br />

<div align="center">
  <img src="docs/images/preview-monitor-settings.png" alt="Dedicated Island Settings & System Monitor" width="100%" />
</div>

---

## Download & Install

### Option 1: One-Line Installer (Recommended)

Automatically downloads the Universal build (Apple Silicon + Intel), verifies SHA-256, clears quarantine, installs to `/Applications`, and launches:

```bash
curl -fsSL https://raw.githubusercontent.com/shitaojian-creator/TarganBar/main/install.sh | bash
```

### Option 2: Manual Download

Grab the Universal build from [Releases](https://github.com/shitaojian-creator/TarganBar/releases/latest):

- `TarganBar-1.0.0-universal.dmg` (4.0 MB) — Open and drag `TarganBar.app` into `Applications`
- `TarganBar-1.0.0-universal.zip` (3.5 MB) — Extract and move into `Applications`

> If macOS shows *"TarganBar is damaged and can't be opened"* for a manually downloaded unsigned build, run once:
> ```bash
> xattr -cr /Applications/TarganBar.app && open -a /Applications/TarganBar.app
> ```

---

## Resource Usage (Measured Ranges)

- **Package Size**: `4.0 MB` Universal DMG / `3.5 MB` ZIP (`arm64 + x86_64`).
- **Physical RAM Footprint**:
  - Cold-start idle (collapsed): **`25 – 45 MB`**
  - Typical active usage (clipboard images, media artwork, settings): **`40 – 100 MB`**
  - Peak under embedded terminal or high-DPI multi-panel interaction: **`100 – 150 MB`**
  - Closing Settings, collapsing the island, and 120s terminal idle automatically release buffers and backing stores.
- **CPU & Processes**: **`0`** idle child processes and near-**`0%`** idle CPU.

---

## Shortcuts & Build from Source

- **Global Shortcuts**: `⌥ Space` toggle island, `⇧ ⌘ V` clipboard search, `⌃ \`` terminal.
- **Accessibility**: Required in `System Settings -> Privacy & Security -> Accessibility` for external mouse wheel, side buttons, and auto-paste.

```bash
git clone https://github.com/shitaojian-creator/TarganBar.git
cd TarganBar
swift test
./scripts/build_app.sh
```

Released under the [MIT License](LICENSE). Third-party components [SwiftTerm](Vendor/SwiftTerm/LICENSE) and [NotchKit](Vendor/NotchKit/LICENSE) are MIT licensed.
