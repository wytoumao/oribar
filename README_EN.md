<div align="center">

<img src="assets/logo.png" width="112" height="112" alt="Oribar Logo" />

# Oribar

**Native, Ultra-Fast, Local-First macOS Launcher, Encrypted Vault & Productivity Suite**

[![macOS](https://img.shields.io/badge/macOS-14.0%2B%20(Liquid%20Glass%20on%2026%2B)-0284C7?style=flat-square&logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.10%2B-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![License](https://img.shields.io/badge/License-GPL--3.0-blue?style=flat-square)](./LICENSE)
[![Release](https://img.shields.io/github/v/release/wytoumao/oribar?style=flat-square)](https://github.com/wytoumao/oribar/releases)
[![Homebrew](https://img.shields.io/badge/Homebrew-Cask-FBB040?style=flat-square&logo=homebrew&logoColor=black)](#option-2-homebrew-cask)

[简体中文](./README.md) | **English**

</div>

---

**Oribar** is a native **Swift (AppKit + SwiftUI)** macOS launcher and desktop productivity studio engineered for instant bilingual search and strict local privacy. It unifies **a Pinyin/fuzzy launcher, an offline AES-256-GCM Local Encrypted Vault, clipboard history & sequential paste, dynamic snippets, screenshot annotation studio, Apple Vision OCR & screen recording, multi-engine translation, streaming AI chat, 33 window tiling layouts, and built-in developer utilities** in one lightweight menu bar app—with zero Electron, zero telemetry, and offline-first execution.

<div align="center">
  <img src="assets/images/02_launcher_glass.png" width="840" alt="Oribar Liquid Glass Launcher Preview" />
</div>

---

## Visual Tour

| Pinyin & Fuzzy Search + QuickLook Preview | Dark Theme & Contextual Action Dock |
| :---: | :---: |
| <img src="assets/images/01_launcher_pinyin.png" width="420" alt="Oribar Pinyin Search" /> | <img src="assets/images/03_launcher_dark.png" width="420" alt="Oribar Dark Theme" /> |

| Local Encrypted Vault (Touch ID + 14-Day Master Check) | Unlocked Vault Item & Concealed Copy |
| :---: | :---: |
| <img src="assets/images/05_vault_locked_14d.png" width="420" alt="Oribar Local Vault 14-Day Verification" /> | <img src="assets/images/04_vault_unlocked.png" width="420" alt="Oribar Local Vault Unlocked" /> |

| Clipboard History & Live Preview | Dynamic Snippets Manager |
| :---: | :---: |
| <img src="assets/images/06_clipboard_preview.png" width="420" alt="Oribar Clipboard Preview" /> | <img src="assets/images/07_snippets.png" width="420" alt="Oribar Snippets Manager" /> |

| Screenshot Annotation & Pixel Loupe | Offline Apple Vision OCR & Screenshot Translate |
| :---: | :---: |
| <img src="assets/images/08_screenshot_annotate.png" width="420" alt="Oribar Screenshot Studio" /> | <img src="assets/images/09_ocr_translate.png" width="420" alt="Oribar Vision OCR and Translate" /> |

| Edge Clothesline & Floating Drag Shelf | Multi-Engine Translate (with Markdown) |
| :---: | :---: |
| <img src="assets/images/10_clothesline_shelf.png" width="420" alt="Oribar Clothesline and Drag Shelf" /> | <img src="assets/images/11_translate.png" width="420" alt="Oribar Multi-Engine Translate" /> |

| Streaming AI Chat with Collapsible Reasoning | DevTools (JSON Formatter / IP / Unix Timestamp) |
| :---: | :---: |
| <img src="assets/images/12_ai_chat.png" width="420" alt="Oribar Streaming AI Chat" /> | <img src="assets/images/13_devtools_json.png" width="420" alt="Oribar DevTools" /> |

| Instant Currency Converter & Calculator | Menu Bar Quick Panel |
| :---: | :---: |
| <img src="assets/images/14_currency_calc.png" width="420" alt="Oribar Currency and Calculator" /> | <img src="assets/images/15_menubar_popover.png" width="280" alt="Oribar Menu Bar Popover" /> |

---

## Key Features

### 1. Local Encrypted Vault (`⌥K`) — Strictly Offline, Zero Cloud Sync
- **True Local Encryption at Rest**: Store logins, API keys/tokens, SSH server notes, bank card references, and private notes encrypted with **AES-256-GCM** and **PBKDF2-HMAC-SHA256** (600,000 iterations) in `~/Library/Application Support/Oribar/Vault/vault.sqlite3`.
- **Touch ID + 14-Day Mandatory Master Password Policy**: Unlock effortlessly day-to-day with **Touch ID**, paired with an automatic **14-day mandatory manual master password verification** cadence so biometric convenience never lets you forget your master passphrase.
- **Launcher Search Ready**: Entry titles and tags remain searchable from the main launcher (`⌥Space`) while encrypted secrets stay sealed until explicitly unlocked.
- **Concealed Pasteboard with Auto-Clear**: Copies secrets via `org.nspasteboard.ConcealedType` / `org.nspasteboard.TransientType` with automatic clipboard expiry so sensitive values never enter Oribar's clipboard history or third-party clipboard monitors.

### 2. Ultra-Fast Launcher & Pinyin Search (`⌥Space`)
- **100% Native Swift**: Built directly on `AppKit`, `SwiftUI`, `Carbon`, `Vision`, `ScreenCaptureKit`, and `SQLite` as a non-activating menu bar panel (`NSNonactivatingPanel`) that preserves active window focus.
- **Bilingual Matching**: Supports full Pinyin, Pinyin initials, polyphone matching, CamelCase acronyms, custom aliases, and frecency ranking.
- **Built-in Multi-Format QuickLook**: Syntax-highlighted source code with selectable copy, Markdown, PDF, images, media playback controls, expandable `.zip`/folder trees, and `⌘L` metadata inspection.
- **Directory Drill-Down & Modifier Badges**: Type `/` or `~` for horizontal filesystem navigation; hold `⌘` or `⌥` for instant numeric action badges and press `⌘K` to expand the contextual action dock.

### 3. Clipboard History, Sequential Paste & Dynamic Snippets (`⇧⌘C` / `⌥N`)
- **Dual-View Clipboard**: Switch between stacked list and horizontal bottom card strip with plain-text paste (`⌥V`), category filters (`⌥1–6`), multi-item merge, pinning, inline editing, and default password-manager exclusions.
- **Sequential Pasteboard (`⌘T`)**: Step through queued clipboard items (FIFO/LIFO) or split multi-line blocks straight into a sequential paste queue.
- **Dynamic Snippets (`⌥N`)**: Organize plain text, source code, scripts (Shell / AppleScript / Python / JS / Swift), and AI prompts with interactive placeholders (`{date}`, `{time}`, `{input:...}`, `{dropdown:...}`, `{clipboard}`, `{uuid}`, `{random}`, `{cursor}`) plus `.orisnp` / `.oriconfs` bundle import/export.

### 4. Screenshot Studio, Vision OCR & Screen Recording (`⇧⌘A` / `⌥A` / `⇧⌥R` / `⇧⌘D`)
- **Smart Region & Window Capture (`⇧⌘A`)**: Window-edge snapping, RGB/HEX/HSL pixel loupe, geometric shapes, arrows, 3 highlighter styles, dot mosaic/blur, step badges, spotlight, and beautified frames.
- **Pinning, Clothesline & Drag Shelf (`⇧⌘D`)**: Floating Pin windows, screen-edge Clothesline dock, and Drag Shelf.
- **Offline Apple Vision OCR & Background Removal (`⌥A`)**: On-device multi-language OCR & QR recognition, aligned Screenshot Translate, and one-click foreground cutout (`VNGenerateForegroundInstanceMaskRequest`).
- **MP4 & GIF Screen Recording (`⇧⌥R`)**: Hardware-accelerated H.264 MP4 and configurable animated GIF export via `ScreenCaptureKit`.

### 5. Translate, Streaming AI Chat, Window Tiling & Utilities (`⌥D` / `⌥I` / `⌥F`)
- **Multi-Engine Translate (`⌥D`)**: Compare translation engines side-by-side with Markdown formatting and spoken playback.
- **Streaming AI Chat (`⌥I`)**: Supports DeepSeek (including collapsible reasoning chains) and OpenAI-compatible providers with switchable role presets (`⌘1–9`) and one-click Paste Reply.
- **All-in-One Toolbox**: Floating Quick Notes (`⌥F`), recursive calculator, 160+ currencies at fixed built-in rates (not live) & 8 unit converters, JSON formatter, Unix timestamp converter, IP lookup, Process Killer, 19 macOS System Commands, inline `>` shell runner, browser bookmark/tab search, and 33 built-in window tiling presets.

---

## Default Keyboard Shortcuts

| Feature | Default Shortcut | URL Scheme |
| :--- | :--- | :--- |
| Open Launcher Search | `⌥Space` | `oribar://search?q=...` |
| Local Encrypted Vault | `⌥K` | `oribar://vault` (`oribar://vault?action=new`) |
| Clipboard History | `⇧⌘C` | `oribar://clipboard` |
| Snippets Manager | `⌥N` | — |
| Screenshot & Annotation | `⇧⌘A` | `oribar://screenshot` |
| Screen / GIF Recording | `⇧⌥R` | `oribar://record` (`?format=mp4\|gif`) |
| Floating Drag Shelf | `⇧⌘D` | `oribar://shelf` |
| Input Translate | `⌥D` | `oribar://translate?q=...` |
| Offline OCR / QR | `⌥A` | `oribar://ocr` |
| AI Chat | `⌥I` | `oribar://ai?q=...` |
| Quick Notes | `⌥F` | `oribar://notes` |
| Preferences | `⌘,` | `oribar://settings` |

> Every hotkey can be customized in **Preferences (`⌘,`)**, including double-tap modifier triggers.

---

## Getting Started

### Requirements
- **macOS 14.0 (Sonoma)** or later (macOS 26+ enables native **Liquid Glass** styling)
- **Apple Silicon** Mac. There is no download for Intel Macs yet: the source compiles for Intel, but we have not tried it on one

### Option 1: Build from Source
Only Apple Command Line Tools (`xcode-select --install`) are required—no full `Xcode.app` download needed:

```bash
git clone https://github.com/wytoumao/oribar.git
cd oribar

# Build Release .app bundle at ./build/Oribar.app (runs strip -S to remove debug symbol paths)
./scripts/build_app.sh release

# Launch Oribar
open ./build/Oribar.app
```

On first launch, grant macOS permissions as prompted in **System Settings → Privacy & Security**:
1. **Accessibility**: Required for global hotkeys and paste automation.
2. **Screen Recording**: Required for screenshots, Vision OCR, and MP4/GIF recording.
3. **Touch ID / Keychain (Optional)**: Enables Touch ID unlock for Local Vault and secure storage (`io.oribar.app.secrets`) for optional API keys.

### Option 2: Homebrew Cask
Add this repository as a tap, then install (the cask is [`Casks/oribar.rb`](./Casks/oribar.rb)):

```bash
brew tap wytoumao/oribar https://github.com/wytoumao/oribar
brew install --cask wytoumao/oribar/oribar
```

Apple has not notarized Oribar, so macOS blocks it the first time. Go to **System Settings → Privacy & Security** and click **Open Anyway**.

---

## Privacy & Outbound Network Summary

- **Zero Telemetry**: Zero analytics SDKs, zero tracking, zero background crash reporters.
- **Offline Core**: Launching, Local Vault, Clipboard, Snippets, Screenshots, Apple Vision OCR, Calculator, DevTools, and Window Tiling run 100% offline. Oribar goes online **only** when you ask it to: for translation (Google Translate's public endpoint by default, plus any other service you turn on), AI chat (the endpoint you set up), public IP lookup (`ipwho.is`), and web searches, which open in your browser.
- **Keychain Protection**: Optional API keys are stored in macOS Keychain (`io.oribar.app.secrets`), never in plaintext config files.

See [`SECURITY.md`](./SECURITY.md) for the complete privacy architecture and vulnerability disclosure policy.

---

## Architecture & Testing

```text
Sources/
├── OribarCore/         # Models, PinyinEngine, SQLiteStore, VaultCrypto (AES-256-GCM), ConcealedPasteboard, Hotkeys, URLSchemeRouter
├── OribarSearch/       # SearchAggregator, FileIndex, Navigation, Bookmarks, WindowMgmt, OribarNotesStore, VaultSearchProvider
├── OribarClipboard/    # ClipboardStore, SequentialPasteQueue, SnippetStore & SnippetTemplateEngine
├── OribarExtensions/   # Calculator, Currency, TranslationService, AIChatService, DevToolsEngine, SystemCommandProvider
├── OribarCapture/      # ScreenCapture, AnnotationRenderer, ScrollingStitcher, Vision OCR & Background Removal, MP4/GIF Recorder
├── OribarUI/           # AppKit/SwiftUI floating panels, VaultViews, Settings, Menu Bar, UISnapshot Runner
├── OribarAppRuntime/   # AppContainer composition root & adapters
└── OribarApp/          # Application lifecycle & --self-test-capture
```

Run the static hygiene guard and the full Swift Testing suite:

```bash
./scripts/verify_static.sh
```

See [`CONTRIBUTING.md`](./CONTRIBUTING.md) for development guidelines and [`CHANGELOG.md`](./CHANGELOG.md) for release notes.

---

## License

Licensed under the [GNU General Public License v3.0 (GPL-3.0)](./LICENSE).
