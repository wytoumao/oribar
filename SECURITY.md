# Security & Privacy Policy

## Local-First Privacy Architecture

**Oribar（折羽）** is designed from the ground up as a local-first macOS desktop application:

- **Zero Telemetry**: Oribar contains no analytics SDKs, usage tracking, or remote crash reporting.
- **Local Encrypted Vault (`⌥K`)**:
  - Credentials, API keys, SSH/server notes, bank card references, and private notes are encrypted locally with **AES-256-GCM** using keys derived via **PBKDF2-HMAC-SHA256** (600,000 iterations) and stored in `~/Library/Application Support/Oribar/Vault/vault.sqlite3` (never synced to any cloud).
  - Supports daily **Touch ID** unlock paired with a **14-day mandatory master password verification** policy so the master password is regularly verified and never forgotten.
  - Copies secrets through a **Concealed Pasteboard** (`org.nspasteboard.ConcealedType` & `org.nspasteboard.TransientType`) with automatic clipboard expiry so secrets are excluded from Oribar's own clipboard history and third-party clipboard monitors.
- **Local SQLite Storage**: Clipboard history, text snippets, quick notes, and settings remain strictly on your Mac inside `~/Library/Application Support/Oribar/` (`oribar.sqlite3` and `config.json`).
- **Sensitive Clipboard Exclusions**: Password managers and concealed/transient pasteboard types are excluded from clipboard recording by default.
- **API Keys in macOS Keychain**: User-supplied API keys for optional Translation or AI Chat services are stored in the system Keychain (`io.oribar.app.secrets`), never in plaintext config files.

---

## Outbound Network Disclosure

Oribar makes **no background network calls at launch**. Outbound HTTPS requests occur **only** when you explicitly invoke an online feature:

| Feature | Endpoint(s) | Trigger |
|---|---|---|
| Public IP & GeoIP lookup | `ipwho.is` | Only in the launcher's IP lookup (`ip`, then Tab). Private and local addresses are never sent |
| Web search | Google, Bing, Baidu, GitHub, Zhihu, Bilibili, Wikipedia, ChatGPT, or a link you add, opened in your browser | Only when you open a web search row |
| Translation services | Google Translate's public endpoint by default; DeepL, Baidu, Youdao, Tencent Cloud, Caiyun or an OpenAI-compatible service if you turn them on | Only when submitting text in Translate (`⌥D`) or Screenshot Translate |
| AI Chat | OpenAI-compatible / DeepSeek / DashScope / SiliconFlow endpoints configured with your own API key | Only when sending a prompt in AI Chat (`⌥I`) |

All core features—App & File Pinyin Search, Local Encrypted Vault, Clipboard History, Snippets, Quick Notes, Calculator, JSON/Timestamp DevTools, Screenshot & Annotation, Offline Apple Vision OCR/QR, Background Removal, Screen/GIF Recording, and Window Management—work **100% offline**.

---

## Supported Versions

Security fixes are maintained on the latest release from `main`:

| Version | Supported |
|---|---|
| `1.0.x` | Yes |
| `< 1.0.0` | No |

---

## Reporting a Vulnerability

If you discover a security vulnerability (for example: cryptographic flaw in Local Vault, concealed pasteboard leakage, command injection in snippet/terminal execution, unsafe `oribar://` URL routing, or privilege escalation):

1. **Do NOT open a public GitHub issue** with exploit details.
2. Report privately via **GitHub Security Advisories** at `https://github.com/wytoumao/oribar/security/advisories/new`.
3. Include:
   - Affected Oribar version and macOS version (`sw_vers`).
   - Clear reproduction steps or minimal proof of concept.
   - Estimated impact and suggested fix (if available).

We aim to acknowledge vulnerability reports within **72 hours** and publish a coordinated fix promptly.
