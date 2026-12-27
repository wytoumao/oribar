# Changelog

All notable changes to **Oribar（折羽）** are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.7] - 2026-12-27

### Fixed
- **Looking up an IP address works.** `ip` + Tab asked a service that refuses secure connections without a paid key. Oribar then showed your Mac's address on the local network as "Public IP". It now asks `ipwho.is`, and when a lookup fails it says so instead of showing a wrong address.
- **`ip 8.8.8.8` + Tab looks up that address.** It used to look up your own. Private, local and incomplete addresses are never sent.
- **Typing after Tab stays in the list you opened.** After Tab on rows such as `kill`, `bookmark` or `bd`, the first letters dropped you back into a normal search. They now filter that list, or search that site. If you press Return before the filtered process list appears, Oribar shows the list first and ends nothing until you press Return again.
- **Return opens the same list as Tab.** On rows such as `kill`, `bookmark`, `cd` or `json`, Return searched that list for the keyword itself, or emptied the Launcher. It now opens the list with an empty search field, and `kill chrome` starts with `chrome` as the filter. Pressing Return twice quickly does not end a process.
- **"Open Search" in the menu bar menu no longer empties a pinned Launcher.**

## [1.0.6] - 2026-12-20

### Changed
- **The DMG is signed with a different self-signed certificate.** macOS identifies apps by their certificate, so after upgrading from 1.0.4 or earlier you need to grant Accessibility and Screen Recording again (remove the old Oribar entry in System Settings › Privacy & Security, or run `tccutil reset Accessibility io.oribar.app` and `tccutil reset ScreenCapture io.oribar.app`), and click "Always Allow" the first time Keychain asks about Oribar's Vault or AI keys. Settings, history and Vault data are kept. Later releases keep this certificate.

### Fixed
- **No more lines across the screen while you move a window.** Dragging the Launcher (or the clipboard) drew thin cyan guide lines through the middle of the screen, a vertical one right away because the Launcher opens centered. It also pulled the window to the center when you got close. The guides and the snapping are gone, and so is the Settings › General › Alignment Drag Guides switch.
- **Moving the Launcher is smooth now.** Oribar used to move the window itself after each mouse event, so it landed one screen refresh behind the pointer and the drag looked choppy. macOS now moves the window with the pointer. On a 60 Hz display, the delay from pointer to window dropped from about 17 ms (median) and 19–25 ms (p90) to 2.5 ms and 6 ms. The window starts following once the pointer has moved about 9 pt, then catches up and stays under it.

## [1.0.5] - 2026-12-19

### Fixed
- **Double-clicking a clipboard row no longer leaves you to press ⌘V yourself without saying why.** Double-click, Return and ⌘1–9 paste the row straight into the app you opened the clipboard from, which macOS only allows once Oribar has the Accessibility permission. Without it Oribar used to copy the row and stay silent. It now asks macOS for the permission (once per launch) and shows a message that the row was copied and how to allow direct paste.
- **Settings › Permissions pills announce their state.** VoiceOver now reads "Granted" / "Not granted"; before, only the icon color showed it.
- **Launch at Login now works.** The switch in Settings → General used to only remember your choice; Oribar now adds itself to macOS's login items (System Settings › General › Login Items) when it is on, and removes itself when it is off. If you already had the switch on, Oribar registers itself the next time it starts. If you remove Oribar from Login Items in System Settings, the switch follows. It only takes effect for Oribar installed in an Applications folder.

## [1.0.4] - 2026-12-19

### Fixed
- **Filter popovers close properly.** The Launcher filter, the Clipboard card-view filter and the Snippets placeholder menu now close when you click outside them, Esc closes only the popover (not the whole window), and hiding the window no longer leaves them open the next time it appears.
- **The Launcher can now be moved by its search bar.** Dragging the empty leading edge of the search bar moves the window, and typing right after the drag still goes into the search field.
- **Dragging a file result no longer closes the Launcher or leaves a stray line on screen.** The Launcher stays visible while you drag a file row, the dragged row image no longer gets stuck mid-screen, and a single click selects a row at once instead of waiting for a possible double-click.
- **Alignment guides only appear while a panel itself is moving.** Dragging a file out of a panel no longer draws full-screen guide lines.
- **The menu bar menu stays fully on screen.** It is now sized before it opens, so its top edge is no longer pushed above the screen.

## [1.0.3] - 2026-12-17

### Fixed
- **Search bar no longer reappears after closing the clipboard mid-drag.** 1.0.2 stopped the preview and sequential panels from coming back, but on a real desktop the search bar still popped up when the mouse button was released. The whole stack now stays hidden until the next open.

## [1.0.2] - 2026-12-17

### Fixed
- **No ghost clipboard panels after closing mid-drag.** If you hid the clipboard (hotkey / Esc) while still holding the mouse on the drag grip, releasing the button used to bring the preview / sequential panels back on screen. The drag is now cancelled when the window hides.
- **Sequential-paste panel no longer covers the list.** After dragging the clipboard near the right screen edge the preview flips to the left of the list, and the sequential panel was placed on top of the list. It is now placed beside the whole list + preview group.

## [1.0.1] - 2026-12-17

### Fixed
- **Clipboard window can now be moved.** Drag the grip (⋮⋮) or the empty edge of the search bar (or the header row in Card view) and the whole clipboard stack — group bar, search bar, list, preview and sequential panels — moves together. The position is remembered while Oribar is running and is always pulled back onto a visible screen when the clipboard reopens. The search field itself and the list rows are unaffected (clicking still selects instantly).
- **Card view: search field stays at the top.** With no matching results the search field used to drop to the middle of the card strip (present since 1.0.0); it is now pinned to the 42 pt header row.

## [1.0.0] - 2026-12-15

### Added
- **Local Encrypted Vault (`⌥K`)**:
  - Offline local-only secret vault backed by **AES-256-GCM** encryption and **PBKDF2-HMAC-SHA256** key derivation in `Vault/vault.sqlite3`.
  - Supports Accounts, API Keys/Tokens, Servers/SSH, Bank Cards, and Secure Notes with searchable titles/tags directly from the main launcher (`⌥Space`) while keeping secret payloads encrypted until unlocked.
  - Daily **Touch ID** quick unlock combined with a **14-day mandatory master password** verification policy and auto-lock timer.
  - One-click **Concealed Pasteboard** copy (`org.nspasteboard.ConcealedType` / `TransientType`) with automatic clipboard clearing.
- **Core Launcher & Pinyin Search Engine (`⌥Space`)**:
  - Non-activating floating launcher (`800×600`, `480pt / 319pt` split) plus `61pt` minimal bar mode and customizable global hotkeys.
  - Sub-millisecond cached search with full Pinyin, initials, polyphone matching, CamelCase acronyms, custom aliases, per-item hotkeys, and frecency ranking.
  - Built-in QuickLook preview pane (syntax-highlighted code, Markdown, PDF, images, media bar, expandable `.zip`/folder trees, and `⌘L` metadata view).
  - Horizontal file navigation (`/` and `~`), `⌘N` quick document creation, and contextual Action Dock (`⌘` / `⌥` modifier overlays and `⌘K` expansion).
- **Clipboard History & Dynamic Snippets (`⇧⌘C` / `⌥N`)**:
  - Dual-view clipboard manager (stacked list & horizontal card grid) with `⌥1–6` type filters, plain-text paste (`⌥V`), multi-select merge, inline editing, and password-manager exclusions.
  - Sequential Pasteboard (`⌘T`) with FIFO/LIFO stepping and multi-line splitting.
  - Snippets Manager (`⌥N`) with dynamic placeholders (`{date}`, `{time}`, `{input}`, `{dropdown}`, `{clipboard}`, `{uuid}`, `{random}`, `{cursor}`), script execution, and `.orisnp` / `.oriconfs` archive import/export.
- **Screenshot Studio, Vision OCR & Screen Recording (`⇧⌘A` / `⌥A` / `⇧⌥R` / `⇧⌘D`)**:
  - Interactive region & window capture with RGB/HEX/HSL pixel loupe, shapes, arrows, 3 highlighter styles, mosaic/blur, step badges, spotlight, and beautifier backgrounds.
  - Horizontal & vertical scrolling stitch, desktop Pin windows, edge Clothesline dock, and floating Drag Shelf (`⇧⌘D`).
  - Offline Apple `Vision` multi-language OCR & QR decoding (`⌥A`), aligned Screenshot Translate, foreground Background Removal, and H.264 MP4 / animated GIF recording (`⇧⌥R`).
- **Translate, AI Chat, Window Tiling & Utilities (`⌥D` / `⌥I` / `⌥F`)**:
  - Multi-engine Translate (`⌥D`) with AI Word Dictionary, Markdown rendering, and TTS playback.
  - Streaming AI Chat (`⌥I`) supporting DeepSeek / OpenAI-compatible providers, collapsible reasoning blocks, role shortcuts (`⌘1–9`), and one-click Paste Reply.
  - 33 built-in Window Management tiling presets + custom grid builder, Quick Notes (`⌥F`), recursive Calculator with Chinese uppercase currency numerals, 150+ currency & 8 unit converters, JSON formatter, Unix timestamp converter, IP lookup, Process Killer, 19 macOS System Commands, inline `>` terminal runner, and browser bookmark/tab search.
  - 9 Classic themes + native macOS 26+ Liquid Glass theme, 8-tab Preferences (`⌘,`), and Menu Bar quick panel.
