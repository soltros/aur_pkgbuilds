# Soltros AUR PKGBUILDs

Arch Linux User Repository (AUR) `PKGBUILD` recipes maintained by Soltros.

## Packages

### Binary / Repackaged (`-bin`)

| Package | Version | Architectures | Description |
|---|---|---|---|
| `bitwarden-bin` | 2026.10.4 | `x86_64` | Bitwarden password manager desktop client |
| `brave-bin` | 1.100.59 | `x86_64`, `aarch64` | Brave web browser (binary release) |
| `browseros-bin` | 0.52.1.1 | `x86_64` | BrowserOS (BrowserClaw) AI-native Chromium browser |
| `chatgpt-bin` | 26.1120.50957 | `x86_64`, `aarch64` | ChatGPT desktop application for Linux |
| `codex-bin` | 0.172.0 | `x86_64`, `aarch64` | OpenAI Codex CLI (prebuilt musl binary) |
| `discord-bin` | 1.0.171 | `x86_64` | Discord desktop client |
| `fresh-editor-bin` | 0.5.9 | `x86_64` | Fresh terminal editor |
| `hellonzb-bin` | 1.5.1 | `any` | HelloNzb Java Swing Usenet NZB downloader |
| `lichii-bin` | 410 | `x86_64`, `aarch64` | Lichii native Nintendo Switch emulator (extracted AppImage) |
| `recomplauncher-bin` | 0.90.0_beta.69 | `x86_64` | RecompLauncher native desktop application |
| `sharpemu-bin` | 0.0.8_ember | `x86_64` | SharpEmu multi-system emulator |
| `silo-bin` | 1.2.2 | `x86_64` | Silo browser picker with browser profile support |
| `vacuumtube-bin` | 2.1.1 | `x86_64`, `aarch64` | VacuumTube YouTube TV desktop client |
| `waterfox-bin` | 6.7.9 | `x86_64`, `aarch64` | Waterfox web browser |
| `zettlr-bin` | 4.11.0 | `x86_64` | Zettlr Markdown editor |

### Source-Built

| Package | Version | Architectures | Description |
|---|---|---|---|
| `hyprland-settings` | 0.3.2 | `x86_64`, `aarch64` | Cinnamon-inspired Ratatui settings center for Hyprland |
| `addwater` | 1.3 | `any` | Utility to install and update the Firefox GNOME theme |
| `hideout` | 0.9.13 | `x86_64` | GTK4/libadwaita GUI frontend for pass/GnuPG |
| `pantheon-studio` | 0.2.0 | `x86_64`, `aarch64` | Vala/GTK4/Granite desktop entry override editor |
| `quick-settings-tray` | 1 (`42992bb`) | `any` | GNOME Shell Quick Settings Tray extension |
| `sshtui` | 0.1.0 | `x86_64`, `aarch64` | Ratatui SSH client with key management and file transfers |
| `termsmith` | 0.2.0 | `x86_64`, `aarch64` | GTK4/Granite Alacritty profile manager |
| `vpn-manager` | 0.2.0 | `any` | GTK4/libadwaita Tailscale & WireGuard profile switcher |
| `xemu-perf` | 0.8.139 | `x86_64`, `aarch64` | Experimental Vulkan shader cache build of xemu |
| `xenia` | `95a5c3e` | `x86_64` | Xbox 360 emulator (pinned master revision) |

## Building Packages

On Arch Linux:

```bash
./build_all.sh                  # Build and install all packages one by one
./build_all.sh --dry-run        # Preview build order
./build_all.sh --build-only     # Build without installing
./build_all.sh --package sshtui # Build and install one package
```

Or build a single package:

```bash
cd <package-dir>
makepkg -si
```

## Updating PKGBUILDs

```bash
./update_pkgbuilds.sh --dry-run   # Scan upstream releases and print report
./update_pkgbuilds.sh --package sshtui --dry-run # Check the SSHtui main branch
./update_pkgbuilds.sh             # Update outdated PKGBUILDs and build/install with makepkg
```
