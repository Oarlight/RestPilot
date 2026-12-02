<div align="center">
  <img src="Resources/AppIcon.png" width="108" height="108" alt="RestPilot icon" />
  <h1>RestPilot</h1>
  <p>A calm, local-first macOS menu bar app for eye breaks, stand breaks, and hydration.</p>
  <p>
    <a href="https://github.com/Oarlight/RestPilot/releases/latest"><img src="https://img.shields.io/github/v/release/Oarlight/RestPilot?style=flat-square&color=DF6A34" alt="Latest Release" /></a>
    <img src="https://img.shields.io/badge/macOS-13%2B%20Universal-333333?style=flat-square" alt="macOS 13+ Universal" />
    <a href="LICENSE"><img src="https://img.shields.io/github/license/Oarlight/RestPilot?style=flat-square" alt="MIT License" /></a>
  </p>
  <p>
    <strong><a href="https://github.com/Oarlight/RestPilot/releases/latest">Download Latest Release (.dmg)</a></strong>
    &nbsp;·&nbsp;
    English | <a href="README.zh-CN.md">简体中文</a>
  </p>
</div>

<p align="center">
  <img src="docs/screenshots/water-overlay.jpg" width="49%" alt="Hydration overlay with quick cups and custom ml input" />
  <img src="docs/screenshots/eye-overlay-dark.jpg" width="49%" alt="Dark frosted eye break overlay" />
</p>

<table>
  <tr>
    <td align="center" width="44%">
      <img src="docs/screenshots/menu-popover.png" width="260" alt="Menu bar popover" />
    </td>
    <td align="center" width="56%">
      <img src="docs/screenshots/pre-break-notice.png" width="380" alt="15-second pre-break notice" />
      <br /><br />
      <sub>Non-intrusive 15s notice before breaks — snooze or skip without losing keyboard focus.</sub>
    </td>
  </tr>
</table>

## Highlights

- **Gentle full-screen breaks** — Translucent desktop frosted blur adapts to your screen brightness (no flashbangs, no pitch-black cutoffs), with a 15-second pre-break notice.
- **Standalone hydration reminders** — Dedicated full-screen check-ins spaced cleanly away from eye/stand breaks; log with one-tap custom cups, `Return`, or inline custom `ml` input.
- **Natural away & lock awareness** — Locking your Mac during a break lets it finish naturally; stepping away resets your focus cycle, and long breaks (≥ 30 min) clear earlier rest debt.
- **Rest debt without nagging** — Skipped rest gently extends future breaks when you're free, while always letting you snooze or skip immediately.
- **100% local & native** — Built purely with SwiftUI & AppKit. Zero accounts, zero telemetry, zero third-party dependencies.

## Install

**Homebrew:**

```bash
brew install --cask oarlight/tap/restpilot
```

**Or direct download:**

1. Download **`RestPilot-v*-macos-universal.dmg`** from [**GitHub Releases**](https://github.com/Oarlight/RestPilot/releases/latest) (Apple Silicon & Intel).
2. Open the DMG and drag **RestPilot** into **Applications**.

> [!NOTE]
> RestPilot is open-source and ad-hoc signed (not notarized by Apple). If macOS blocks the first launch, run:
> ```bash
> xattr -cr /Applications/RestPilot.app
> ```
> or allow it in **System Settings → Privacy & Security → Open Anyway**.

<details>
<summary><strong>Build from source (for contributors)</strong></summary>

Requires macOS 13+ and Swift 6.0+.

```bash
swift test
zsh scripts/build-app.sh
open outputs/RestPilot.app
```

</details>

## Privacy & License

All settings, hydration logs, and custom images stay strictly on your Mac — RestPilot makes zero network requests.

Released under the [MIT License](LICENSE).
