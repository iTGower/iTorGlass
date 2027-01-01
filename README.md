<p align="center">
  <img src=".github/assets/itor-icon.png" width="128" height="128" alt="iTor app icon" />
</p>

<h1 align="center">iTor</h1>

<p align="center">
  <strong>A native, frosted-glass BitTorrent client built with SwiftUI &amp; libtorrent for macOS (Apple Silicon & Intel).</strong>
</p>

<p align="center">
  Inspect files before downloading, organize transfers with a collapsible frosted-glass sidebar, create and seed torrents in one click, and enjoy a native macOS experience without visual clutter.
</p>

<p align="center">
  <a href="https://github.com/iTGower/iTorGlass/releases">Download the latest release (v1.4.0)</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-15.6%2B-111111?logo=apple" alt="macOS 15.6 or later" />
  <img src="https://img.shields.io/badge/Universal-Apple%20Silicon%20%26%20Intel-111111" alt="Universal (Apple Silicon & Intel)" />
  <img src="https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&amp;logoColor=white" alt="Swift" />
  <img src="https://img.shields.io/badge/license-GPL--3.0--only-6E56CF" alt="GPL-3.0-only" />
  <img src="https://img.shields.io/github/downloads/ITGower/iTorGlass/total?style=flat&label=Downloads" />
</p>

<p align="center">
  <img src=".github/assets/itor-screen-main.png" alt="iTor Main Window (Translucent)" width="48%" />
  <img src=".github/assets/itor-screen-opaque.png" alt="iTor Main Window (Opaque Mode)" width="48%" />
</p>

<p align="center">
  <img src=".github/assets/itor-screen-create.png" alt="Create Torrent" width="48%" />
  <img src=".github/assets/itor-screen-inspector.png" alt="Torrent Inspector" width="48%" />
</p>

<p align="center">
  <img src=".github/assets/itor-screen-about.png" alt="About & Auto-Updater" width="48%" />
  <img src=".github/assets/itor-screen-settings.png" alt="Downloads Settings" width="48%" />
</p>

## What's New in v1.4.0

- **Unified Frosted Glass &amp; Liquid Glass Design.** Every window—the main transfer list, Torrent Inspector, Settings, Create Torrent, Add Torrent review, and About panel—uses translucent macOS materials with crisp contrast and native system dialogs.
- **Collapsible Left Sidebar.** Filter transfers instantly across **All**, **Downloading**, **Seeding**, **Completed**, and **Paused** with live item counters, plus quick-access actions for **Create Torrent…** and **Settings…**.
- **Refreshed iTor Visual Identity.** Custom application icon, `.torrent` document icon, animated wordmark in Settings, and isometric data-flow onboarding artwork in both Light and Dark appearances.
- **Built-in Torrent Creator &amp; Instant Seeding (`⇧⌘N`).** Create `.torrent` files directly from **File → Create Torrent… (`⇧⌘N`)** or the sidebar with automatic piece sizing, tracker configuration, and one-click immediate seeding.
- **Native Menu Bar Controls (`Downloads → Sort By` &amp; `Language`).** Sort transfers instantly by **Date Added**, **Name**, **Size**, or **Status** (**Ascending** / **Descending**), and switch between **System Language** or any of the **7 supported languages** directly from the macOS menu bar.

## Core Capabilities

- **Choose before downloading.** Open a `.torrent` file or magnet link, inspect its contents, pick only the files you need, and choose any destination folder.
- **Batch Quick Add.** Open multiple `.torrent` files at once with a unified summary or review each transfer individually.
- **Smart queue prioritization.** Enable automatic queue management (1, 5, 10, or 15 active downloads) so shorter downloads finish sooner while paused transfers preserve progress.
- **Sequential downloading.** Prioritize earlier pieces of media files so playback can begin while the download is still in progress.
- **One-step performance presets.** Switch between **Halo**, **Orbit**, and **Nova** profiles instead of manually tuning low-level `libtorrent` parameters.
- **Seven languages built in.** Full interface localization in English, Russian, German, Spanish, French, Japanese, and Simplified Chinese.

## Installation

1. Download **`iTor-1.4.0.dmg`** from the [Releases](https://https://github.comiTGower/iTorGlass/releases) page.
2. Open the disk image and drag **iTor** into your **Applications** folder.
3. Because **iTor** is distributed without Apple Developer notarization, on first launch click **Done** in the Gatekeeper dialog, open **System Settings → Privacy &amp; Security**, and click **Open Anyway**.
## Requirements &amp; Building from Source

- **Runtime:** Mac with **Apple Silicon or Intel** processor running **macOS 15.6 (Sequoia) or later**.
- **Building from source:** Xcode 16.4 or later.
  1. Clone `https://https://github.comiTGower/iTorGlass.git`.
  2. Open `iTor.xcodeproj` in Xcode.
  3. Select the **iTor** scheme and build for **My Mac**.

Prebuilt Universal (`arm64` + `x86_64`) dependencies (`OpenSSL` and `libtorrent`) are located in `Vendor/Artifacts` and can be rebuilt via `Scripts/build-openssl.sh` and `Scripts/build-libtorrent.sh`.

## Privacy

**iTor** collects zero analytics, telemetry, or usage statistics. All session data, preferences, and transfer states stay strictly local on your Mac.

## License &amp; Attribution

**iTor** is licensed under the **GNU General Public License v3.0 (GPL-3.0-only)** — see [LICENSE](LICENSE) and [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).  
Based on the open-source [Shatl](https://github.com) BitTorrent client, redesigned and extended with the **iTor** frosted-glass interface, collapsible sidebar navigation, and custom visual assets.
