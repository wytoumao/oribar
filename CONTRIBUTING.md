# Contributing to Oribar

Thank you for considering contributing to **Oribar**! Whether you are reporting a bug, improving documentation, refining translations, or submitting code, every contribution helps make this native macOS productivity suite faster and more reliable.

---

## Prerequisites

- **macOS 14.0 (Sonoma)** or later (macOS 26+ recommended when testing native Liquid Glass styling).
- **Swift 5.10+** via Apple Command Line Tools (`xcode-select --install`). A full `Xcode.app` installation is **not required**.

Verify your environment:

```bash
swift --version
sw_vers
```

---

## Repository Structure

```text
oribar/
├── Package.swift
├── scripts/
│   ├── build_app.sh              # Builds & signs ./build/Oribar.app (with strip -S)
│   ├── verify_static.sh          # Static hygiene + full Swift Testing suite
│   ├── verify_test_catches_bugs.py
│   ├── run_live_e2e.sh           # Real desktop E2E checks (requires unlocked macOS)
│   └── verify_all.sh             # Full static + build + snapshot + live E2E delivery gate
├── Sources/
│   ├── OribarCore/               # Models, PinyinEngine, SQLiteStore, VaultCrypto, ConcealedPasteboard, GlobalHotkeyManager, ThemeTokens, oribar:// URLSchemeRouter
│   ├── OribarSearch/             # SearchAggregator, FileIndexEngine, FileNavigation, Bookmarks, WindowMgmt, OribarNotesStore, VaultSearchProvider
│   ├── OribarClipboard/          # ClipboardStore, PasteboardClient, SequentialPasteQueue, SnippetStore & SnippetTemplateEngine
│   ├── OribarExtensions/         # Calculator, Currency, TranslationService, AIChatService, DevToolsEngine, SystemCommandProvider
│   ├── OribarCapture/            # ScreenCapture, AnnotationRenderer, ScrollingStitcher, Vision OCR & Background Removal, MP4/GIF Recorder
│   ├── OribarUI/                 # AppKit/SwiftUI floating panels, VaultViews, Settings, Menu Bar, UISnapshot Runner
│   ├── OribarAppRuntime/         # AppContainer composition root & service adapters
│   └── OribarApp/                # App lifecycle & --self-test-capture entry point
└── Tests/
    ├── OribarCoreTests/
    ├── OribarSearchTests/
    ├── OribarClipboardTests/
    ├── OribarExtensionsTests/
    ├── OribarCaptureTests/
    └── OribarAppTests/
```

---

## Building & Verification

### 1. Static Hygiene & Unit Tests
All test suites use Apple's **Swift Testing** framework (`import Testing`, `@Suite`, `@Test`, `#expect`, `#require`) so builds remain compatible with Command Line Tools without requiring Xcode:

```bash
# Run the static guard + full Swift test suite (190 tests across 6 modules)
./scripts/verify_static.sh

# Run tests for a specific module
swift test --filter OribarCoreTests
```

### 2. Build the `.app` Bundle
```bash
# Build Release .app bundle at ./build/Oribar.app
./scripts/build_app.sh release

# Launch locally
open ./build/Oribar.app
```

### 3. Bug Catalog & Live Desktop E2E
```bash
# Verify cataloged regressions
python3 scripts/verify_test_catches_bugs.py

# Full verification + live macOS desktop E2E (requires Accessibility & Screen Recording permissions)
./scripts/verify_all.sh
```

---

## Pull Request Guidelines

1. **Fork & Branch**: Create a focused branch from `main` (e.g., `feat/custom-search-engine` or `fix/vault-auto-lock`).
2. **Respect Module Boundaries**: Keep shared contracts and crypto in `OribarCore`, views in `OribarUI`, wiring in `OribarAppRuntime`, and feature engines in their dedicated target.
3. **Add Tests for Runtime Changes**: New search rankers, vault security rules, snippet variables, calculators, or Vision pipelines must include unit tests in the corresponding `Tests/Oribar*Tests/` target.
4. **Local-First & Zero Telemetry**: Never introduce analytics SDKs, remote crash reporters, or silent background network requests.
5. **macOS Security & TCC Respect**: Never attempt to bypass macOS Accessibility, Screen Recording, Keychain, or Gatekeeper checks; degrade gracefully with clear user guidance.
6. **Clean Hygiene**: Run `./scripts/verify_static.sh` before pushing so no personal paths or credentials ever enter the repository.

---

## Reporting Issues

- Search [existing issues](https://github.com/wytoumao/oribar/issues) first to avoid duplicates.
- Include your macOS version (`sw_vers`), architecture (`arm64` / `x86_64`), and clear reproduction steps.
