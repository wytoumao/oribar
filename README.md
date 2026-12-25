<div align="center">

<img src="assets/logo.png" width="112" height="112" alt="Oribar（折羽）Logo" />

# Oribar（折羽）

**原生、极速、离线优先的 macOS 全能启动器、本地加密保险库与生产力套件**

[![macOS](https://img.shields.io/badge/macOS-14.0%2B%20(Liquid%20Glass%20on%2026%2B)-0284C7?style=flat-square&logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.10%2B-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![License](https://img.shields.io/badge/License-GPL--3.0-blue?style=flat-square)](./LICENSE)
[![Release](https://img.shields.io/github/v/release/wytoumao/oribar?style=flat-square)](https://github.com/wytoumao/oribar/releases)
[![Homebrew](https://img.shields.io/badge/Homebrew-Cask-FBB040?style=flat-square&logo=homebrew&logoColor=black)](#方式二homebrew-cask-安装)

**简体中文** | [English](./README_EN.md)

</div>

---

**Oribar（折羽）** 是一款完全使用原生 **Swift（AppKit + SwiftUI）** 构建的 macOS 全能启动器与桌面效率工作台。从底层针对中英文混合检索与离线隐私安全设计，将**拼音启动器、AES-256-GCM 本地加密保险库、剪贴板与顺序粘贴、动态文本片段、全能截图标注、Apple Vision OCR 与录屏、多引擎翻译、流式 AI 对话、33 种窗口平铺及开发者工具**融为一体——零 Electron、零遥测上报、核心能力全部离线运行。

<div align="center">
  <img src="assets/images/02_launcher_glass.png" width="840" alt="Oribar Liquid Glass Launcher Preview" />
</div>

---

## 界面一览

| 拼音/首字母检索与右侧 QuickLook 预览 | 深色主题与动作底座 |
| :---: | :---: |
| <img src="assets/images/01_launcher_pinyin.png" width="420" alt="Oribar Pinyin Search" /> | <img src="assets/images/03_launcher_dark.png" width="420" alt="Oribar Dark Theme" /> |

| 本地加密保险库（Touch ID + 14 天强制主密码） | 本地保险库解锁详情与隐私剪贴板复制 |
| :---: | :---: |
| <img src="assets/images/05_vault_locked_14d.png" width="420" alt="Oribar Local Vault 14-day Verification" /> | <img src="assets/images/04_vault_unlocked.png" width="420" alt="Oribar Local Vault Unlocked" /> |

| 剪贴板历史与实时预览 | 动态文本片段编辑器 |
| :---: | :---: |
| <img src="assets/images/06_clipboard_preview.png" width="420" alt="Oribar Clipboard Preview" /> | <img src="assets/images/07_snippets.png" width="420" alt="Oribar Snippets Manager" /> |

| 全能截图标注与像素取色放大镜 | Apple Vision OCR 与截图覆盖翻译 |
| :---: | :---: |
| <img src="assets/images/08_screenshot_annotate.png" width="420" alt="Oribar Screenshot Studio" /> | <img src="assets/images/09_ocr_translate.png" width="420" alt="Oribar Vision OCR and Translate" /> |

| 晾衣架边缘停靠与浮动拖放架 | 多引擎聚合翻译（支持 Markdown） |
| :---: | :---: |
| <img src="assets/images/10_clothesline_shelf.png" width="420" alt="Oribar Clothesline and Drag Shelf" /> | <img src="assets/images/11_translate.png" width="420" alt="Oribar Multi-Engine Translate" /> |

| 流式 AI 对话（支持思考过程折叠） | 开发者工具（JSON 格式化 / IP / 时间戳） |
| :---: | :---: |
| <img src="assets/images/12_ai_chat.png" width="420" alt="Oribar Streaming AI Chat" /> | <img src="assets/images/13_devtools_json.png" width="420" alt="Oribar DevTools" /> |

| 汇率换算与中文大写金额计算器 | 菜单栏快捷面板 |
| :---: | :---: |
| <img src="assets/images/14_currency_calc.png" width="420" alt="Oribar Currency and Calculator" /> | <img src="assets/images/15_menubar_popover.png" width="280" alt="Oribar Menu Bar Popover" /> |

---

## 核心特性

### 1. 本地加密保险库（`⌥K`）— 仅限本机，绝不上云
- **真·本地静态加密**：账号密码、API Key/Token、服务器/SSH 凭据、银行卡备忘与私密笔记使用 **AES-256-GCM** 与 **PBKDF2-HMAC-SHA256**（600,000 次迭代）加密存储在 `~/Library/Application Support/Oribar/Vault/vault.sqlite3`，无任何云端同步通道。
- **Touch ID + 14 天强制主密码校验**：日常可凭 **Touch ID** 秒开；每满 **14 天**强制要求手动输入一次主密码，确保生物识别便捷性与主密码长期记忆可靠性兼得，支持空闲自动锁定。
- **主启动器检索直达**：在主搜索框直接输入条目标题或标签即可定位条目（明文载荷保持锁定直到解锁），无需先打开完整管理窗口。
- **隐身隐私剪贴板（Concealed Pasteboard）**：一键复制通过 `org.nspasteboard.ConcealedType` / `org.nspasteboard.TransientType` 写入系统剪贴板并触发自动清理，自动绕过 Oribar 剪贴板历史与第三方剪贴板监听工具。

### 2. 极速启动器与拼音检索引擎（`⌥Space`）
- **原生 SwiftPM 无依赖构建**：基于 `AppKit`、`SwiftUI`、`Carbon`、`Vision`、`ScreenCaptureKit` 与 `SQLite` 开发，常驻菜单栏且不抢占当前前台窗口焦点（`NSNonactivatingPanel`）。
- **中英拼音检索**：支持全拼、首字母（例如输入 `wyy` 秒搜网易云音乐）、多音字匹配、驼峰缩写、自定义别名与 Frecency 使用频率加权排序。
- **内置多格式 QuickLook 预览**：支持代码语法高亮与文本选区复制、Markdown、PDF、图片、音视频控制条、`.zip` 压缩包与目录树展开预览，以及 `⌘L` 文件元信息面板。
- **目录钻取与快捷动作底座**：输入 `/` 或 `~` 进入横向路径导航；长按 `⌘` / `⌥` 显示数字快捷角标，按 `⌘K` 展开底部上下文动作栏。

### 3. 剪贴板历史、顺序粘贴与动态片段（`⇧⌘C` / `⌥N`）
- **双视图剪贴板**：支持堆叠列表与底部横向卡片视图，内置纯文本粘贴（`⌥V`）、类型过滤（`⌥1–6`）、多选合并粘贴、置顶收藏与行内编辑，默认排除常见密码管理器条目。
- **顺序粘贴板（`⌘T`）**：支持 FIFO / LIFO 队列逐条推进粘贴，可将多行文本一键拆分为顺序队列。
- **文本片段（`⌥N`）**：支持纯文本、代码、Shell / AppleScript / Python / JS / Swift 脚本与 AI 提示词，支持 `{date}`、`{time}`、`{input:...}`、`{dropdown:...}`、`{clipboard}`、`{uuid}`、`{random}`、`{cursor}` 等动态占位符，支持 `.orisnp` / `.oriconfs` 归档导入导出。

### 4. 全能截图、Vision OCR 与录屏工作室（`⇧⌘A` / `⌥A` / `⇧⌥R` / `⇧⌘D`）
- **框选与智能窗口捕捉（`⇧⌘A`）**：自动吸附窗口与控件边界，自带像素级取色放大镜（RGB / HEX / HSL），支持矩形/箭头/画笔、3 种荧光笔、圆点马赛克/高斯模糊、序号标注、聚光灯与背景美化圆角阴影。
- **桌面贴图、晾衣架与拖放架（`⇧⌘D`）**：支持桌面 Pin 图、屏幕边缘晾衣架暂存与浮动拖放架。
- **Apple Vision 离线 OCR 与去背景（`⌥A`）**：本地离线识别多语言文本与二维码、截图覆盖翻译，并调用 `VNGenerateForegroundInstanceMaskRequest` 一键抠图。
- **屏幕录像与 GIF（`⇧⌥R`）**：基于 `ScreenCaptureKit` 导出 H.264 MP4 与高帧率 GIF 动图。

### 5. 多引擎翻译、流式 AI 对话与效率小工具（`⌥D` / `⌥I` / `⌥F`）
- **聚合翻译（`⌥D`）**：支持并行调用内置或自备密钥翻译源、Markdown 渲染与系统朗读。
- **流式 AI 对话（`⌥I`）**：支持 DeepSeek（含推理模型思考过程折叠块）及 OpenAI 兼容接口，支持角色预设与 `⌘1–9` 快速切换、一键回贴到原焦点窗口。
- **内置实用效率插件**：快速笔记（`⌥F`）、支持中文大写金额的递归计算器、160 多种货币换算（内置固定汇率，不是实时行情）与 8 类单位换算、JSON 校验格式化、Unix 时间戳互转、IP 查询、进程查杀、`>` 内联命令运行器、浏览器书签/标签页检索以及 33 种窗口平铺预设。

---

## 默认快捷键一览

| 功能模块 | 默认快捷键 | URL Scheme（可配合终端/自动化） |
| :--- | :--- | :--- |
| 打开主启动器搜索 | `⌥Space` | `oribar://search?q=...` |
| 本地加密保险库 | `⌥K` | `oribar://vault`（快速存入 `oribar://vault?action=new`） |
| 剪贴板历史 | `⇧⌘C` | `oribar://clipboard` |
| 文本片段管理器 | `⌥N` | — |
| 区域截图与标注 | `⇧⌘A` | `oribar://screenshot` |
| 屏幕录像 / GIF | `⇧⌥R` | `oribar://record`（支持 `?format=mp4\|gif`） |
| 浮动拖放架 | `⇧⌘D` | `oribar://shelf` |
| 输入翻译面板 | `⌥D` | `oribar://translate?q=...` |
| 离线 OCR / 二维码识别 | `⌥A` | `oribar://ocr` |
| AI 对话助手 | `⌥I` | `oribar://ai?q=...` |
| 快速笔记 | `⌥F` | `oribar://notes` |
| 偏好设置 | `⌘,` | `oribar://settings` |

> 所有快捷键均可在 **偏好设置（`⌘,`）** 中自由重绑，支持单击热键与双按修饰键触发。

---

## 快速开始

### 系统要求
- **macOS 14.0（Sonoma）** 或更高版本（macOS 26+ 可启用原生 **Liquid Glass** 视觉效果）
- **Apple 芯片**的 Mac。Intel 的 Mac 暂时没有安装包：源码能编译出 Intel 版，但还没在 Intel 机器上试过

### 方式一：从源码构建运行（推荐开发者）
只需安装 Apple Command Line Tools（`xcode-select --install`），无需下载完整 Xcode：

```bash
git clone https://github.com/wytoumao/oribar.git
cd oribar

# 构建 Release .app 包（位于 ./build/Oribar.app，已内置 strip -S 剥离调试符号路径）
./scripts/build_app.sh release

# 启动运行
open ./build/Oribar.app
```

首次启动时，请按系统弹窗提示在「系统设置 → 隐私与安全性」中按需授予：
1. **辅助功能（Accessibility）**：用于全局快捷键与粘贴回贴操作；
2. **屏幕录制（Screen Recording）**：用于区域截图、Vision OCR 与录屏；
3. **Touch ID / 钥匙串访问（可选）**：用于本地加密保险库快捷解锁与安全存储第三方 API Key。

### 方式二：Homebrew Cask 安装
先把本仓库加为 Tap，再安装（Cask 文件是 [`Casks/oribar.rb`](./Casks/oribar.rb)）：

```bash
brew tap wytoumao/oribar https://github.com/wytoumao/oribar
brew install --cask wytoumao/oribar/oribar
```

Oribar 没有经过 Apple 公证，第一次打开会被 macOS 拦下。到「系统设置 → 隐私与安全性」里点「仍要打开」即可。

---

## 隐私与安全承诺

- **零后台遥测**：不含任何统计埋点、设备指纹上报或第三方崩溃收集 SDK。
- **核心离线运行**：启动器检索、本地保险库、剪贴板、片段、截图、Apple Vision OCR 与窗口管理 100% 本地完成。只有你主动做这几件事时才会联网：翻译（默认发给 Google 翻译的公开接口，你启用的其他翻译服务也会收到）、AI 对话（发给你自己配置的接口）、查询公网 IP 与归属地（`ipwho.is`），以及在浏览器里打开网页搜索。
- **API 密钥安全**：第三方接口密钥统一写入 macOS 钥匙串 `io.oribar.app.secrets`，不落地明文配置文件。

详细信息与漏洞私密披露流程请参阅 [`SECURITY.md`](./SECURITY.md)。

---

## 模块架构与测试

项目采用标准 Swift Package Manager 多模块解耦架构：

```text
Sources/
├── OribarCore/         # 核心模型、拼音检索引擎、SQLiteStore、VaultCrypto (AES-256-GCM)、隐私剪贴板、热键与 URL 路由
├── OribarSearch/       # 多源聚合检索、文件索引、目录导航、浏览器集成、窗口预设、Notes 与 Vault 搜索提供器
├── OribarClipboard/    # 剪贴板历史、顺序粘贴队列、文本片段与动态模板引擎
├── OribarExtensions/   # 计算器、汇率/单位换算、多引擎翻译、流式 AI 对话、开发者工具与系统命令
├── OribarCapture/      # 截图标注渲染、长图拼接、Apple Vision OCR/抠图、MP4/GIF 录制
├── OribarUI/           # AppKit/SwiftUI 非激活浮窗、本地保险库视图、偏好设置、菜单栏与 UI 快照生成器
├── OribarAppRuntime/   # 依赖注入容器与跨模块适配器
└── OribarApp/          # 应用入口、生命周期管理与 --self-test-capture
```

运行静态卫生守卫与全部单元测试（Swift Testing 框架）：

```bash
./scripts/verify_static.sh
```

更多开发规范、目录结构与提交流程请参阅 [`CONTRIBUTING.md`](./CONTRIBUTING.md)，版本变更记录见 [`CHANGELOG.md`](./CHANGELOG.md)。

---

## 开源许可

本项目基于 [GNU General Public License v3.0 (GPL-3.0)](./LICENSE) 开源。
