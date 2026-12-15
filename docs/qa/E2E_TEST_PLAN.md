# Oribar 全界面逐屏 E2E 测试计划（真人 QA 视角 · 代码根因已核对版）

> 版本：2026-12-15 · 下文行号以当前工作区源码为准
> 输入：真机 `/Applications/Oribar.app` 逐屏实操记录（F1–F8）+ `Sources/OribarUI/`、`Sources/OribarAppRuntime/` 源码逐行核对
> 写法：每屏先列**源码里真实存在的控件**，再写**正常高频用例（N）**与**乱搞/误用用例（C）**，每条带**通过标准**与**自动化层级**。
>
> 置信度标记（重要，别当成全部已证实）：
> - **【代码确认】**：源码里直接能看到原因，行号已给出。
> - **【强推测】**：代码证据强，但还没在真机上做针对性复现。
> - **【待验证】**：只是风险点，需要先跑用例确认是否成立。

### 层级图例

| 标记 | 含义 | 放哪里 |
| --- | --- | --- |
| **E2E** | 真机桌面黑盒，**零污染或可自清理**（前后快照比对 `config.json` / `io.oribar.app.plist` / `NSPasteboard.general` / 数据库文件 hash） | `scripts/run_live_e2e.sh` 的 Swift driver |
| **IT** | 高危、破坏性、会写用户数据、会动系统状态、需要 mock 的用例 | `Tests/OribarAppTests`（进程内黑盒：真 ViewModel + 真 Controller + 临时 SettingsStore/SQLite/Pasteboard） |
| **E2E+IT** | 真机测可见行为（只读部分），破坏性部分在 IT 里补齐 | 两边都有 |
| **MANUAL** | 物理边界（多显示器、真实睡眠/锁屏、真麦克风、TCC 首次授权弹窗） | 报告里列 `MANUAL_VERIFY`，不假装通过 |

---

## 第一部分：已验证问题清单 F1–F8（实测现象 + 代码级根因）

| # | 界面 | 严重度 | 实测现象 | 代码级根因 | 置信度 |
| --- | --- | --- | --- | --- | --- |
| **F1** | Translate | 高 | 窗口在 `(575,38) 560×340`，紧贴菜单栏；标题和右上角 History/Settings/Pin 被裁掉一半（AX y=33，比窗口顶 y=38 还高）；打开时 `AXTextArea foc=false`，没有占位提示 | ① `TranslateWindowController.show()`（`TranslateAndAIChatAndNotesViews.swift:382-426`）**没有调用** `focusFirstEditableTextField()`。Launcher（`LauncherViews.swift:1354`）和 Clipboard（`ClipboardAndSnippetsViews.swift:1528/1606`）都调用了，Translate 漏了 → 打开时没有焦点。② 窗口顶边算法是 `y: visible.maxY - size.height - 4`（`:396`），贴着菜单栏下沿；`TranslateGeometry.menuBarTopOffset = 34`（`ThemeTokens.swift:147`）定义了但全仓**没有任何地方使用**。③ `preferredPanelHeight` 把头部+输入区高度写死成 `176`（`:207`），但真实固有高度是 header 36 + 编辑器 62…92 + 6 + 按钮行约 24 + 10 + 语言栏 36 ≈ 174…204，再加滚动区最小 160，超过 340 → `NSHostingView` 把内容居中后上下各裁一截，AX 子元素就跑到了窗口上沿外面。④ `OribarTextEditor(text:font:foregroundColor:)`（`:91-96`）没传 `placeholder:`，AI 输入框传了（`:643`）→ Translate 没有占位提示。⑤ 字数显示 `\(count)/150`，但 `performTranslate` 没有任何 150 字限制 → 这个计数只是装饰 | ①②④⑤ 代码确认；③ 强推测（溢出量需要用 AX frame 实测） |
| **F2** | Launcher | 高 | `oribar://search?q=` 打开后输入框是空的，但列表和预览仍显示几小时前的 `832 = 128*6.5`；输入 `bd` 250ms 后还在显示 | `LauncherViewModel.refreshSearchInternal`（`ServiceContracts.swift:1316-1380`）只设置 `isSearching = true`，**不清空也不标记 `items` 为过期**；`items` 只在新结果返回后才替换（`:1374`）。`show()`（`LauncherViews.swift:1305-1356`）清空了 `queryText`，但保留了旧 `items`，所以空查询要等默认结果算完才刷新。另一个副作用：在过期结果上按 `⌘3`，`executeRow`（`:1556`）会把 `selectedItemIndex` 设成 2，再进 `executeSelectedAction`，发现查询已变就重新搜索，并把 `selectedItemIndex` **重置为 0**（`:1510`）→ 执行的是**新结果的第 1 行**，不是用户看见的第 3 行。用鼠标直接点过期行也会执行过期项 | 代码确认（⌘N 错行是强推测，需要用例跑红） |
| F2b | Launcher 直达 | 低 | `Search Baidu for "(((1/0"` 的预览里出现写死的 `OFFLINE` 示例热榜 | `HotListService.fetchHotList`（`BrowserAndDirectLinkProvider.swift:956-968`）只有 `github` 会联网，其余（baidu/zhihu/bilibili/google）**永远**返回 `curatedFallbackFeeds` 里的 3 条写死数据，界面标 `OFFLINE / 离线示例`（`PreviewPaneViews.swift:879`）。标签是诚实的，但内容和搜索词无关 | 代码确认 |
| **F3** | AI Chat | 中 | 左侧 6 个角色都没有选中高亮；`AI Provider Setup` 弹层半透明，能看到底下的 "Configure API Key"，底层光标还在闪；未发送的草稿 `hello` 关窗再开仍在 | ① 默认 `selectedRoleID = "assistant"`（`ServiceContracts.swift:2552`），但启动后 `AppContainer.swift:508` 用 `AIChatService` 的角色替换了 `roles`，它们的 ID 是 `role.oribar.default` / `role.translator` / … / `role.text.polish`（`AIChatService.swift:140-180`），**没有同步重置 `selectedRoleID`** → 没有任何行满足 `role.id == selectedRoleID`（`TranslateAndAIChatAndNotesViews.swift:522`），所以没有高亮；`selectedRole` 回退到 `roles[0]`（`:2571`）。② 弹层背景用 `tokens.cardBackground`，glass 风格下 alpha 是 **0.72**（`ThemeTokens.swift:206/231`）→ 透字。③ 弹层是同一窗口内的 `.overlay`，底层 `OribarTextEditor` 仍是 first responder → 光标在闪，键盘输入可能进到底层。④ `hide()` 不清 `draftPrompt` → 草稿残留（可能是故意的，但缺少清空入口）。⑤ 侧栏显示 `⌘1…⌘6`，但 AI 窗口**完全没有处理这些按键的代码**（全仓 grep 不到）→ 快捷键是假的。⑥ 弹层输入框直接绑定 `viewModel.providerConfig`（`:779-781`），`Cancel` 只关弹层**不回滚**；`Use DeepSeek Preset` 会立即改掉内存里的 `selectedModel`，按 Cancel 后模型药丸已经变成 `deepseek-reasoner`。⑦ `API Key` 用的是普通 `OribarTextField`，**明文显示**（录屏/共享屏幕会泄露） | ①②⑤⑥⑦ 代码确认；③ 强推测 |
| **F4** | Clipboard | 中 | 搜索无结果时是一整块 400×542 灰板，没有空态文字；搜 `Image` 匹配不到 5 条 `Image 1001×579`；对图片行点 Edit 会打开文本编辑器 `Edit Clip`，内容是 `Image 1001×579`；图片预览底栏显示 `14 chars` | ① `listRowsContent`（`ClipboardAndSnippetsViews.swift:510-530`）只有 `ForEach`，**没有空分支**。② 列表标题来自 `singleLineSummary` = `"Image \(w)×\(h)"`（`ClipboardModels.swift:358-364`，Adapter `ClipboardAndSnippetsAdapters.swift:241-243`），但搜索 `matchItem`（`ClipboardStore.swift:659-728`）只匹配 `plainText`/OCR/文件名/URL/hex/来源 App → **屏幕上看见的字搜不到**。③ 行内 Edit 按钮 `onEdit: { viewModel.editingItem = item }`（`:521`）和 `⌘E`（`:1981`）**都不检查类型**。④ 保存时 UI 先乐观更新 `items[idx].text`（`:437-446`），之后 Store 的 `updateText` 对图片抛出 `invalidEditTarget`（`ClipboardStore.swift:412`），只发一条错误消息 → **界面显示被改了，库里没改**，UI 和数据不一致。⑤ 预览底栏统一用 `item.text.count`（`:1061`），而 `"Image 1001×579"` 正好 **14 个字符** → 解释了 `14 chars`。正确值应该来自 `metricsSummary`（`ClipboardModels.swift:382-385`，已经实现了"尺寸 · 文件大小"）。⑥ 行内 Preview 按钮是 `onPreview: { isPreviewPopoverVisible.toggle() }`，**不先聚焦该行** → 焦点在第 1 行时点第 3 行的预览，弹出的是第 1 行 | 全部代码确认 |
| F4b | Clipboard | **高（数据丢失）** | （新发现，未实测）`⇧⌘⌫` 和右键 `Clear Unpinned` | `handleKeyDown`（`:1986-1989`）→ `viewModel.clearUnpinned()`（`ServiceContracts.swift:1803-1812`）**没有任何确认**；而且 UI 只删当前过滤后可见的未置顶项，`service.clearUnpinned()` 却清空**全库**所有未置顶记录 → 搜索 `abc` 时按 ⇧⌘⌫，以为只删 3 条，实际删光整个历史。右键 `Delete (⌘⌫)` 同样没有确认和撤销 | 代码确认 |
| **F5** | Settings | 中→**高** | Clipboard 页 `Ignored Apps` 贴底截断，没有增删入口；Search 页默认停在第 3 项；`Reset Defaults` 有没有防误触？ | ① **`Reset Defaults` 没有任何确认**：`OribarPillButton("Reset Defaults") { try? settingsStore.resetToDefaults() }`（`SettingsViews.swift:1742-1744`）→ `replace(with: .default)` 直接 `persistSnapshot` 写盘（`SettingsStore.swift:748-760`）。**单击即把 config.json 全部覆盖成默认值，不能撤销，`try?` 把写盘错误也吞掉了**。连带清掉自定义热键、自定义窗口布局、搜索路径、翻译引擎、主题等。② `@UIState private var searchSubTab = 2 // 0=Docs, 1=Apps, 2=Exclusions`（`:588`）→ 默认值写死成 Exclusions。③ `Ignored Apps` 只是一个 `ForEach(snap.clipboardIgnoredBundleIDs) { Text(bid) }`（`:1019-1029`），**根本没有增删控件**，不是被遮住，是没做。`Retention Days` 也只是只读文本（`:1006-1008`）。④ 附带发现：`Usage & About` 的热力图在 `usageStats` 不够时用 `((week * 3 + day * 5) % 9)` **生成假活跃度**（`:1706`）→ 新用户会看到伪造的使用记录 | 全部代码确认 |
| **F6** | 环境 | 提示 | General 页的权限药丸应与系统实际授权状态一致（已授权 `✓`，未授权 `!`） | 权限状态取决于测试机的 TCC 设置，不是 Bug。影响：未授权时窗口管理和跨 App `⌘V` 自动粘贴会被系统拦截 → 相关用例应报 `BLOCKED`，不能算 PASS 或 FAIL | 环境事实 |
| **F7** | DevTools / 窗口布局 | 中 | `json {"ok":true,"n":42}` 显示 `JSON Formatted (Valid)`，但右侧预览 `result` 行只显示 `{`；Dock 按钮被截成 `Copy Pretty J...` | ① `result` 行出现在**元数据表模式**里：`isMetadataMode` 是 `LauncherViewModel` 上的常驻 `@Published`（`ServiceContracts.swift:1241`），切换入口有 `⌘L`（`LauncherViews.swift:1499`）、预览头按钮（`PreviewPaneViews.swift:97/105`），以及**对不支持二级模式的条目按 Tab**（`ServiceContracts.swift:1431`，比如计算器结果 `832`）。它**从不在查询变化或 hide/show 时重置** → 之前在计算器上按过一次 Tab，之后所有预览都卡在元数据表。元数据行是 `.lineLimit(1).truncationMode(.middle)`（`PreviewPaneViews.swift:330-335`），多行 JSON 只显示第一行 `{`。正常模式下 `.json` 会走 `JSONFormatterPreviewView`（`:191`）。② **Custom Layout 构建器不能删步骤**：只有 `+ Add Step`（`LauncherViews.swift:1079`），每行只有类型/单位/Val/Offset，没有删除按钮。③ **`Save & Apply` 绕过校验**：直接 `settingsStore.update { $0.customWindowLayouts.append(layout) }`（`:1083-1088`），**从不调用**会校验空名、重名、无效步骤的 `WindowManagementService.saveCustomLayout`（`WindowManagementService.swift:302-329`）→ 连点 3 次就在 config.json 里存 3 条同名 `Workspace Split`。④ `deleteCustomLayout`（`:331`）**全仓没有任何 UI 调用** → 保存的布局永远删不掉。⑤ Val/Offset 输入框绑定是 `String(format:"%.0f")` + `Double($0)`：清空时 `Double("")` 是 nil，值不变、内容弹回原数字；不能输入小数；允许负数和 `99999` | 全部代码确认（JSON 当时是哪个入口触发的元数据模式属于强推测） |
| **F8** | OCR / 截图翻译 | **高（测试盲区）** | `oribar://screenshot` 和 `oribar://record` 拖拽后能看到选区和工具栏；但 `oribar://ocr` 和 `oribar://screenshot-translate` 拖拽 `(280,150)->(780,260)` 1 秒后 `wins=1`，截图里却只有 Chrome，看不到选区、OCR 结果窗或翻译浮层 | **这不是"什么都没出现"，而是"出现了但截图拍不到"**：① OCR/翻译模式下 `pendingOverlayAction` 不为 nil，拖拽 ≥8pt **在 mouseUp 时自动确认**（`CaptureAndShelfViews.swift:486-495`；点窗口 `:470-481`）→ `confirmCapture` 立即拆掉全屏选区覆盖层（`ExtensionsAndCaptureAdapters.swift:714-716`）→ 所以截图里没有选区框。② 然后 `presentOCRPopoverWindow()`（`:1735-1758`）/ `presentScreenshotTranslateWindow()`（`:1760-1785`）弹出结果窗，并且**设置了 `p.sharingType = .none`**（`:1742`、`:1767`）→ 这个窗口对 `screencapture`、`CGWindowListCreateImage`、ScreenCaptureKit **全部不可见**。现在 `run_live_e2e.sh` 用 `/usr/sbin/screencapture -x`（driver `captureScreen()`）截图，**按设计就拍不到**，`wins=1` 正是这个结果窗。③ 结果窗位置是 `NSScreen.main` 的 visibleFrame 正中（`:1740`），**不在选区附近**；`onResignKeyCallback` 会直接 dismiss（`:1745`）→ 驱动脚本只要抢一次焦点（激活 Terminal/osascript）窗口就消失。④ 同样设置了 `sharingType = .none` 的还有：录屏边框 `:1225`、录屏 HUD `:1254`、录制完成窗 `:1342`、录制条 `:1362`、抠图窗 `:1724` → 这些窗口在**录屏开始后**同样拍不到（12d 能拍到，是因为那时还是开始前的选区覆盖层） | ①②③ 代码确认；"截图拍不到"是根据 macOS `NSWindow.sharingType` 文档语义推出来的，需要用下面 S13 的 CGWindowList 断言做一次真机确认 |
| F9（新） | 键盘清洁遮罩 | 高 | （新发现，未实测）`cleanscreen` 遮罩写着 "Input is locked… Hold Esc for 2 seconds to unlock" | `presentKeyboardCleanOverlay()`（`AppContainer.swift:584-604`）用的是普通 **borderless `NSWindow`**（默认 `canBecomeKey == false`），没有安装任何键盘监听；`holdProgress` 固定传 `0.0` → **"长按 Esc 2 秒"根本没实现**，"输入已锁定"也不成立：擦键盘时按到的键会进到**原来那个 App**（比如正在编辑的文档）。只覆盖 `NSScreen.main`，其他显示器不遮。唯一出口是 `Unlock Now` 按钮。该命令 `needsConfirmation: false`（`SettingsStore.swift:645`） | 强推测（需要 IT 验证 `canBecomeKey` 和按键去向） |
| F10（新） | 系统命令 | 高 | （新发现）误触风险 | `sleep` / `displaySleep` / `activeScreenSaver` / `switchDarkMode` / `switchHiddenFiles` 等都是 `defaultNeedsConfirmation: false`（`SystemCommandProvider.swift:160-177`）→ 输入 `sleep` 后回车，Mac 立刻睡眠。有确认的命令（shutdown/restart/emptyTrash/lockScreen…）：第一次回车弹窗，**第二次回车直接执行**（`LauncherViews.swift:1422-1425` → `performActionExecution` 的 `isConfirmingPending`）→ 按住回车触发键盘重复就能穿透确认。进程列表的 `Kill` / `Force`（`LauncherViews.swift:918-922`）也没有确认 | 代码确认（键盘重复穿透属于强推测） |

### 关键实拍证据

> 实拍 PNG 截屏由 `scripts/run_live_e2e.sh` 生成并写入 `qa-reports/`（已按仓库规范 `.gitignore` 忽略，不入库）。

---

## 第二部分：全局通用断言（每屏用例都会引用）

| 代号 | 断言 | 实现要点 |
| --- | --- | --- |
| **G-FRAME** | 窗口完整落在 `NSScreen.visibleFrame` 内；**所有 AX 子元素 frame ⊂ 窗口 frame**（防 F1 这种内容被裁） | AX 遍历 `AXChildren`，逐个比 `AXPosition/AXSize`，容差 1pt |
| **G-FOCUS** | 打开 ≤150ms 内，第一个可编辑输入框 `AXFocused == true` | 轮询 AX `AXFocusedUIElement` |
| **G-FRESH** | 列表里任何一行都不能来自上一次查询（防 F2） | 输入唯一标记串（比如 `zq7x`），断言每行 title/subtitle 都和当前查询有关；或者断言出现 spinner 时列表已清空或置灰 |
| **G-LEAK** | 关闭后 `CGWindowListCopyWindowInfo(.optionOnScreenOnly)` 里 Oribar PID 的 layer≥0 窗口数恢复到基线（菜单栏状态项除外），**同时统计 `kCGWindowSharingState == 0` 的窗口**（F8：拍不到不等于没有） | 每屏结束都跑 |
| **G-ZERO** | `config.json`、`~/Library/Preferences/io.oribar.app.plist`、`NSPasteboard.general.changeCount` 加内容 hash、剪贴板 / Notes / Snippets 的 SQLite 文件 hash 前后一致 | 现有脚本已有 `hash_or_missing()`，扩展到所有数据文件 |
| **G-PERF** | 热键/URL → 窗口可见 ≤ 150ms；按键 → 高亮变化 ≤ 50ms；输入 → 结果刷新 ≤ 120ms（本地） | 用 `CFAbsoluteTime` 差值，写进报告 |
| **G-TEXT** | 关键文案不被截断（AX `AXValue`/`AXTitle` 和 `AXSize` 对比估算宽度；或 OCR 截图比对完整文字） | 用于 Dock 按钮 `Copy Pretty J...` 这类问题 |
| **G-ESC** | 逐层 Esc：先关最内层（弹层/popover/编辑器），最后才关窗口；多按一次不报错、不误关其他 App 窗口 | |

---

## 第三部分：13 个界面逐屏用例

### S01 · 菜单栏 Popover（`MenuBarController`，`MenuBarAndOnboardingViews.swift:416+`）

**真实控件**（`:324-358`）：头部 `v1.0.0 · Ready`；按钮 `Open Search`、`Open Clipboard`、`Snippets Manager`、`Open Screenshot`、`Screen Recording`、`GIF Recording`、`Drag Shelf`、`Input Translate`、`Open OCR / QR`、`Open GPT AI`、`Oribar Notes`、`Open Settings…`、`Quit Oribar`；`NSPopover.behavior = .transient`（`:81`）。设置里有 `Hide Menubar Icon`。

**正常用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S01-N01 | 单击菜单栏图标 | 150ms 内弹出，箭头对准图标，13 个入口文字完整 | E2E |
| S01-N02 | 依次点 `Open Search`/`Open Clipboard`/`Oribar Notes`/`Open GPT AI`/`Input Translate`/`Snippets Manager`/`Open Settings…` | 每次 popover 先收起，再打开对应窗口并且成为 key window；Esc 关闭后 G-LEAK 回到基线 | E2E |
| S01-N03 | 点 `Open Screenshot` → Esc；点 `Open OCR / QR` → Esc | 出现全屏选区遮罩；Esc 后遮罩消失，`rem=0` | E2E |
| S01-N04 | 点 `Drag Shelf` 两次 | 第一次出现拖放架，第二次收起（toggle） | E2E |
| S01-N05 | 打开 popover 后点桌面空白处 | popover 自动收起（transient），不留残影 | E2E（现有脚本已覆盖 #3） |

**乱搞用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S01-C01 | 1 秒内连点菜单栏图标 10 次 | 最终只有 0 或 1 个 popover，状态和点击次数的奇偶一致；不崩溃、不出现两个 popover | E2E |
| S01-C02 | popover 打开时按全局热键呼出 Launcher | popover 收起，Launcher 获得焦点，没有两个浮层叠在一起 | E2E |
| S01-C03 | 点 `Screen Recording` 后在选区阶段立刻点菜单栏图标 | 选区遮罩不能卡死；Esc 能退出；popover 不出现在遮罩下面 | E2E |
| S01-C04 | 误点 `Quit Oribar` | 【待验证】目前没看到确认；预期至少 Recording 进行中时要拦截；IT 断言录屏中退出不会丢掉未保存的视频 | IT |
| S01-C05 | 开启 `Hide Menubar Icon` 后 | 图标消失，热键仍可用，Settings 可从热键/URL 回来；**不能出现完全进不去的状态** | IT（会改 config） |

---

### S02 · Global Launcher 主搜索（`LauncherPanelController`，`LauncherViews.swift:1256-1540`）

**真实控件**：搜索框（占位文案随状态变化：`Search apps, files, commands, or web…` / `Type keyword to filter…` / `Press Space or Tab to search files…` / `Type ~ or / for path navigation…`，`:325-333`）；`Search Filters (', ,, ~, /)` 按钮 → popover `Full-Text Search '`、`Search Folders ,`、`Home Directory ~`、`Root Directory /`（`:684-687`）；`Pin Window`；`Settings (⌘,)`；搜索中 spinner；`No Results` 空态（`:346`）；分组结果列表；右侧预览（头部有元数据切换和齿轮菜单）；底部 Dock 动作条 + `Expand/Collapse Dock (⌘K)`（`:602`）。
**快捷键**（`:1407-1540`）：`Esc`/`⌘W`（有确认弹窗时先关弹窗）、`↩`、`Tab`/`⇧Tab`、`↓`/`⌃N`、`↑`/`⌃P`（空查询时翻历史）、`⌘↑/⌘↓` 跳 6 行、`←/→` 切 Dock 动作、`⌘A`（焦点丢失时兜底）、`⌘K`、`⌘L`、`⌘T`（Apps First→Documents First→Hybrid 循环）、`⌘,`、`⌘1…9` 执行第 N 行、`⌥1…9` 执行第 N 个 Dock 动作、`⌘Q`/`⌘R`/`⌘E`（Dock 里有 quit/restart/annotate 时）；按住修饰键显示 `⌘` 角标（自测图 04）。内置：计算器、单位/汇率、直达链接（Baidu/Zhihu/Bilibili/GitHub/Google 热榜预览）、书签、拼音。Settings 里有 Minimal Mode、`Retain Query (sec)`、`Force English IME`、Window Position。

**正常用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S02-N01 | 热键呼出 → 输入 `saf` | ≤150ms 可见；G-FOCUS；首行 Safari 高亮；预览显示 App 元信息 | E2E |
| S02-N02 | 输入拼音 `wx`/`weixin` | 微信（如果装了）出现在前 3 行；高亮字符正确 | E2E |
| S02-N03 | 输入 `128*6.5` | 首行 `832`，计算器预览显示表达式和结果；`↩` 复制结果 → **只在 IT 做**（会写剪贴板）；E2E 只断言显示 | E2E（显示）+IT（复制） |
| S02-N04 | 输入 `100 usd to cny`、`5 km to mi` | 有单位/汇率结果；离线时有明确提示，不显示 `NaN` | E2E |
| S02-N05 | 输入 `bd swift` | `Search Baidu for "swift"` 出现在前几行；预览热榜若为示例数据要标 `OFFLINE`（F2b） | E2E |
| S02-N06 | `↓↓↑` / `⌃N⌃P` / `⌘↓` | 高亮每次只移 1 行（⌘↓ 移 6 行），≤50ms，越界会停住 | E2E |
| S02-N07 | 选中 App → `←/→` 切 Dock 动作 → `⌥2` | Dock 高亮跟着变化；`⌥2` 执行第 2 个动作（E2E 只用无副作用动作，比如 Reveal in Finder 之后马上关 Finder 窗口） | E2E |
| S02-N08 | 空查询 `↑` | 翻出最近一次查询；再 `↓` 回到空 | E2E |
| S02-N09 | `⌘T` 三次 | 搜索框左侧模式标记依次是 Apps First → Documents First → Hybrid（Hybrid 时隐藏），结果重新排序 | E2E |
| S02-N10 | `⌘,` | 打开 Settings，Launcher 收起 | E2E |
| S02-N11 | 关闭后在 `Retain Query` 秒数内重开 / 超时后重开 | 未超时：保留查询**和对应结果**；超时：查询清空**且列表立刻是默认项，不是旧结果**（F2） | E2E |

**乱搞用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S02-C01 | **F2 回归**：先搜 `128*6.5`，等结果出来，Esc，等 `retainQuerySeconds+1` 秒，`oribar://search?q=` | 打开后第一帧（≤16ms）列表里**不能有 `832`**；要么为空要么是默认项；spinner 转的时候旧行必须清掉或明显置灰 | E2E（P0） |
| S02-C02 | **F2 回归**：搜 `128*6.5`，然后 30ms 一个字敲 `zq7x` | 每帧采样：只要出现 `832` 和 `zq7x` 同屏就判 FAIL | E2E（P0） |
| S02-C03 | 在 C01 的过期窗口期内按 `⌘3` | 执行的必须是**用户看见的第 3 行**，或者干脆不执行；不能执行新结果的第 1 行（IT 用 mock 搜索服务把延迟设成 500ms 来复现） | IT（P0） |
| S02-C04 | 在过期窗口期内用鼠标点旧的第 2 行 | 不能执行过期项（同上，IT） | IT |
| S02-C05 | 粘贴 5,000 个字符 / emoji `👨‍👩‍👧‍👦` / RTL 文字 / `(((1/0` / `'; DROP TABLE` | 不崩溃，不卡住超过 300ms；计算器显示 `Error` 或不出结果；输入框能 `⌘A`+`⌫` 清空 | E2E |
| S02-C06 | 按住 `⌘` 约 1 秒，然后在角标出现的瞬间松开，同时按 `3` | 不能出现角标残留（修饰键竞态）；`⌘3` 只执行一次 | E2E |
| S02-C07 | 1 秒内交替狂按 `Tab`/`⇧Tab` 20 次（选中的是计算器行） | **不能把 `isMetadataMode` 留在开启状态**（F7 根因）；结束时预览恢复正常 | E2E（P0） |
| S02-C08 | 按 `⌘L` 打开元数据模式 → Esc → 重开 → 输入 `json {"a":1}` | 预览必须是 JSON 格式化视图，不能是元数据表（预期：每次打开或查询变化时重置） | E2E（P0） |
| S02-C09 | 输入时让其他 App 抢焦点（用 `open -a TextEdit`，再切回来） | 未 Pin：Launcher 收起；Pin：保留，焦点回来后 `⌘A` 仍能全选搜索框 | E2E |
| S02-C10 | 连按 50 次热键 | 最终可见状态和奇偶一致；没有两个 Launcher 面板；内存不明显增长 | E2E |
| S02-C11 | Minimal Mode 下输入后删空 | 面板正确收起成极简态，不残留空白结果区 | E2E（模式切换要恢复 config）/IT |
| S02-C12 | 开启 `Force English IME`，用中文输入法时呼出 | 切换到 ASCII 输入法；关闭后**是否恢复原输入法**【待验证：代码里没看到恢复逻辑 `LauncherViews.swift:1317-1319`、`:1385-1389`】 | E2E |

---

### S03 · Launcher 二级 A：文件目录浏览与路径导航

**真实控件**：前缀 `~`、`/`、`,`（只搜文件夹）、`'`（全文）；`inlineFilePath` 内联目录树；`Tab`/`→` 进入文件夹，`⇧Tab`/`←` 返回上级（`ServiceContracts.swift:1417-1450`）；预览：文件夹树、图片、PDF、音视频、压缩包树。

**正常用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S03-N01 | 输入 `~/` | 列出家目录，路径栏显示 `~`；预览是文件夹树 | E2E |
| S03-N02 | `~/` → 选中 `Documents` → `Tab` | 查询变成 `~/Documents/`（展开后的绝对路径），列表刷新 ≤120ms | E2E |
| S03-N03 | 连续 `⇧Tab` 到 `/` | 每次回到上一级；在 `/` 停住不再变化 | E2E |
| S03-N04 | 输入 `'TODO`（全文搜索） | 只返回内容命中项；Full Disk Access 未授权时给明确提示（F6 环境下应提示） | E2E |
| S03-N05 | 选中图片/PDF 文件 | 预览显示图片尺寸 / PDF 首页，不卡 UI | E2E（用测试夹具目录） |

**乱搞用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S03-C01 | 输入不存在的 `~/zz_not_exist_🙃/` | 显示 `No Results`，不崩溃，不卡 spinner | E2E |
| S03-C02 | 进入没有权限的目录 `/private/var/root/` | 明确提示无权限；不能无限转圈 | E2E |
| S03-C03 | 进入有 10 万个文件的夹具目录 | 首屏 ≤500ms；输入过滤不卡主线程（已修过 `.utility` QoS 饥饿问题，作回归） | E2E（用夹具） |
| S03-C04 | 文件夹里 `Tab`→`⇧Tab`→`Tab` 1 秒内 30 次 | 最终路径和最后一次操作一致；没有一闪而过的旧目录 | E2E |
| S03-C05 | 符号链接成环（`a -> b -> a`）的夹具 | 不能无限递归；预览树有深度上限 | IT |
| S03-C06 | 在文件行上按 `⌘⌫`（如果 Dock 有 Move to Trash） | **只在 IT 做**：确认删除需要确认或者可撤销 | IT |

---

### S04 · Launcher 二级 B：窗口管理 33 宫格 + 自定义布局（`oribar://window`，`InlineWindowManagementGridView`，`LauncherViews.swift:934-1145`）

**真实控件**：标题 `Window Management (33 Presets)`；未授权时橙色 `Accessibility Required` 标签（`:962-972`）；`+ Custom Layout` ⇄ `Presets Grid` 切换按钮；每行 5 个预设格（迷你图标 + 名称），底部提示 `33 presets total · Scroll for cross-display & restore actions`；**构建器**：`Layout Name` 输入框、`+ Add Step`、`Save & Apply`、每个步骤 4 个控件（类型下拉、`%`/`pt`、`Val`、`Offset`），**没有删除步骤按钮**。URL：`oribar://window?preset=<id>` 会**直接作用于最前面的窗口**。

**正常用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S04-N01 | `oribar://window` | 33 个格子都在，名称没有截断（G-TEXT），可以滚动到最后一个 | E2E |
| S04-N02 | 测试机 Accessibility 未授权（F6） | 橙色标签可见；点击预设应给 banner 提示，而不是没反应 | E2E |
| S04-N03 | 授权环境：打开一个测试用的 TextEdit 窗口 → 点 `Left Half` | 测试窗口 frame = 屏幕可见区左半（扣掉 gap 设置）；**只能操作驱动脚本自己建的测试窗口** | E2E（环境不满足时 BLOCKED） |
| S04-N04 | 点 `+ Custom Layout` | 构建器显示默认 3 步（alignLeft / resizeWidth 65% / resizeHeight 100%） | E2E |
| S04-N05 | 改名、`+ Add Step`、改类型、`Save & Apply` | **只在 IT 做**：layout 写进 config，并作用于 mock 窗口 | IT |

**乱搞用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S04-C01 | **F7 回归**：连点 `+ Add Step` 20 次 | 预期：每个步骤都有删除按钮，可以删回 1 步（**目前缺失 → 跑红**） | E2E（只看 AX，不保存） |
| S04-C02 | **F7 回归**：Layout Name 清空 → `Save & Apply` | 预期：提示 `Enter a name.`，不写 config（**目前直接写入 → 跑红**） | IT（P0） |
| S04-C03 | **F7 回归**：连点 `Save & Apply` 3 次 | 预期：第 2 次提示 `This name is already in use.`；config 里只有 1 条（**目前 3 条 → 跑红**） | IT（P0） |
| S04-C04 | 保存后想删掉这个布局 | 预期：有删除入口（**目前 UI 没有调用 `deleteCustomLayout` → 跑红**） | IT |
| S04-C05 | `Val` 输入框：清空 / 输入 `abc` / `12.5` / `-50` / `99999` | 清空时允许暂时为空，不能弹回；非数字给提示；负数和超大值被限制或拒绝（`resolvedFrame` 返回 nil 时不能保存） | IT |
| S04-C06 | 构建器切 `Presets Grid` 再切回来 | 草稿保留或明确重置（`@UIState`，二者择一并写进规格） | E2E |
| S04-C07 | `oribar://window?preset=garbage` | 不崩溃，banner 提示无效预设；**不能移动任何用户窗口** | E2E |
| S04-C08 | 最前面是全屏 App 或者 Finder 桌面时点预设 | 给出可理解的失败提示，不报静默错误 | MANUAL |

---

### S05 · Launcher 二级 C：DevTools / JSON / Terminal `>` / 高危系统命令确认 / 键盘清洁遮罩

**真实控件**：
- DevTools 面板 `InlineDevToolsView`（`LauncherViews.swift:1147+`）：分段 `Timestamp`、`Base64 / URL`、`UUID`、`Regex`、`IP Lookup`；`Regenerate`（UUID）。
- JSON 行：`JSON Formatted (Valid)` / `JSON Syntax Error (Line N)`，副标题 `N chars → M lines`；Dock：`Copy Pretty JSON`（主）、`Copy Minified`（`DevToolsEngine.swift:1414-1428`）；预览 `JSONFormatterPreviewView`。
- Terminal：`Terminal Command Runner`、终端 App 下拉、`Run (↩)`，输出区自带复制按钮（`:805-845`）。
- Kill Process：表头 `Process`/`Port`/`Actions`，每行 `Kill`、`Force`（没有确认）。
- 系统命令确认弹窗 `CommandConfirmationModalView`：`Confirm executing "<cmd>"?` / `Once confirmed, this system command cannot be undone.` / `Cancel` / `Confirm`。
- 键盘清洁遮罩：`Screen & Keyboard Clean Mode`、`Input is locked while cleaning. Hold Esc for 2 seconds to unlock.`、`Unlock Now`。

**正常用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S05-N01 | 输入 `json {"ok":true,"n":42}` | 标题 `JSON Formatted (Valid)`；副标题 `18 chars → 4 lines`；**右侧预览显示完整 4 行格式化 JSON**；Dock 主按钮文字完整 `Copy Pretty JSON`（G-TEXT） | E2E（P0，F7） |
| S05-N02 | `json {"ok":tru` | 标题 `JSON Syntax Error (Line 1)`，副标题是可读的错误原因 | E2E |
| S05-N03 | `1734220800` / `ts 2026-12-15` | 时间戳行显示本地时间、ISO、相对时间 | E2E |
| S05-N04 | DevTools 面板切换 5 个分段；UUID 点 `Regenerate` | 每次 UUID 都不同，格式符合 v4；切换分段不残留旧输入 | E2E |
| S05-N05 | `>echo oribar_e2e_$RANDOM` → `↩` | 输出区出现 `$ echo …` 和对应输出；没有非零退出码 | E2E（只读命令） |
| S05-N06 | 输入 `lockscreen` → `↩` | 弹出确认弹窗，文案完整；`Cancel` 或 `Esc` 关闭弹窗，**Launcher 本身不关**（`LauncherViews.swift:1411-1419`） | E2E（只点 Cancel） |
| S05-N07 | 输入 `cleanscreen` → 进入 → 点 `Unlock Now` | 遮罩出现 → 点按钮后消失，G-LEAK 回到基线 | E2E |

**乱搞用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S05-C01 | **F10**：`shutdown` → `↩` 弹窗 → 按住 `↩` 1 秒（键盘重复） | 预期：键盘重复不能触发确认（**用 mock SystemCommandRunner，断言 0 次执行**） | IT（P0） |
| S05-C02 | **F10**：`sleep` → `↩` | 预期：sleep/displaySleep/screensaver 这类会打断用户的命令要么需要确认，要么至少有可见反馈；IT 断言调用次数和确认策略一致 | IT |
| S05-C03 | 确认弹窗出现时按 `↓` | 弹窗关闭（`moveSelection` 清掉 pending），不执行 | IT |
| S05-C04 | 确认弹窗出现时让 Launcher 失焦（切到 TextEdit） | `hide()` 清掉 pending（`LauncherViews.swift:1359-1365`）；重开后不能自动执行，也不能残留弹窗 | E2E（命令选 `lockscreen`，只验证弹窗消失，**绝不点 Confirm**） |
| S05-C05 | **F9**：进入 `cleanscreen` 后敲键盘 `asdf`，焦点原本在测试用 TextEdit | 预期：TextEdit 里**一个字都没有**；长按 Esc 2 秒能解锁并且进度环会动（**按代码推测目前会跑红**） | IT + E2E（TextEdit 是驱动脚本自建的临时文档） |
| S05-C06 | `cleanscreen` 遮罩时接第二块屏 | 所有屏幕都要被遮住 | MANUAL |
| S05-C07 | `>` 后什么都不输直接点 `Run (↩)` / 输入 `>sleep 30` 后马上 Esc | 空命令不执行；长命令在 Esc 后要么被取消要么后台继续但有提示，不能留下僵尸进程（`pgrep -f "sleep 30"`） | E2E |
| S05-C08 | `>rm -rf ~/x`、`>sudo …`、`>:(){ :|:& };:` | **只在 IT 的沙箱 shell 里做**：预期有高危命令拦截或二次确认【待验证：`TerminalRunner` 目前没有黑名单】 | IT |
| S05-C09 | Kill Process 面板误点 `Force` | 预期：有确认，或者至少不能杀掉 Oribar 自己 / `WindowServer` / `loginwindow`（IT 用 mock） | IT |
| S05-C10 | `json` 后面粘贴 5MB 的 JSON | UI 不冻结超过 300ms；预览可滚动；副标题行数正确 | E2E |

---

### S06 · Clipboard History 主界面（`ClipboardWindowController`，`ClipboardAndSnippetsViews.swift:1414+`）

**真实控件**（由 3–4 个浮窗组成：搜索栏 / 分组条 / 列表 / 预览）：
- 搜索栏：`Search Oribar Clipboard History`；`Filter Type (⌥1–⌥6)` → popover（All/Text/Image/File/Link/Color，每项带 `⌥N`）；`Clipboard Options` 齿轮 → `Pause Recording`/`Resume Recording`、`Sequential Pasteboard ⌘T`、`View Mode`（`Dynamic List View` / `Fixed-Row List` / `Card View`）、`Hide Group Bar` / `Always Show Groups`、`Preferences…`；`Pin Clipboard Window (⌥⌘P)`。
- 分组条：`All`、自定义分组、`+` → `New Group`（`Group name`、颜色勾选、`Create`）。
- 列表行：编辑 `square.and.pencil`、预览按钮；底栏 `Selected N, Total M` + `Shortcuts ?` popover；多选时出现 `N items selected` + `Merge (Newline)`。
- 右键菜单（`:550-605`）：`Paste`、`Copy (⌘C)`、`Paste as Plain Text (⌥V)`、`Preview (⌥P)`、`Pin/Unpin (⌘P)`、`Annotate Image`（仅图片）、`Pin to Desktop`、`Convert to Stack Clipboard`、`Splitlines to Stack Clipboard`、`Create Snippet`、`Delete (⌘⌫)`、`Clear Unpinned (⇧⌘⌫)`。
- 快捷键（`:1880-2010`）：`Esc`/`⌘W`（先关编辑器，再关预览，最后全部关闭）、`↑↓`/`⌃P⌃N`、卡片模式 `←→`、`⌘C`、`⌘V`、`↩`、`⌘↩`（纯文本）、`⌥V`、`⌥P`/空查询时 `Space`、`⌘T`、`⌥⌘P`、`⌘P`、`⌘E`、`⇧⌘⌫`、`⌘⌫`、`⌘1…9`、`⌥1…6`。

**正常用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S06-N01 | 热键/`oribar://clipboard` 打开 | ≤60ms（实测 57.3ms）；搜索框自动聚焦；第 1 行高亮；3–4 个浮窗对齐、不重叠 | E2E |
| S06-N02 | `↓↓↑` | 高亮移动 ≤50ms，列表自动滚动到居中 | E2E |
| S06-N03 | 输入已存在文本里的片段 / 拼音首字母 | 命中行高亮匹配字符；`Total` 实时更新 | E2E（用 IT 预置数据更好） |
| S06-N04 | `⌥3`（Image）→ `⌥1`（All） | 只剩图片 → 恢复；筛选图标 active 状态和选择一致 | E2E |
| S06-N05 | 点 `Shortcuts ?` | 弹出 9 行快捷键说明，内容和实际行为一致（逐条在 IT 里核对） | E2E |
| S06-N06 | 齿轮 → `View Mode` 切三种模式 | 切换后布局正确，焦点行保持不变；**会改 config → E2E 结束时切回原模式并比对 hash** | E2E（自清理） |
| S06-N07 | 选中文本行 `↩` / `⌘↩` / `⌥V` 粘贴到测试 TextEdit | 富文本 / 纯文本粘贴正确；面板关闭；`⌘V` 粘贴需要 Accessibility（未授权时报 BLOCKED，见 F6） | IT（写剪贴板）/E2E（需要授权+剪贴板快照恢复） |
| S06-N08 | 图片行 `⌘C` 后在测试文档里 `⌘V` | 粘贴出原图（PNG/TIFF），尺寸正确 | IT |
| S06-N09 | 新建分组 `+` → 输入名称 → `Create` | 分组出现在分组条上并被选中 | IT（写库） |

**乱搞用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S06-C01 | **F4 回归**：输入 `zz_nothing_🙃` | 列表区显示空态文字（比如"没有匹配的记录"），**不能是整块灰板**；`Selected 0, Total 0`；`↩`/`⌘C` 都没有副作用 | E2E（P0） |
| S06-C02 | **F4 回归**：输入 `Image` 或 `1001` | 应该能搜到列表上显示为 `Image 1001×579` 的项（所见即所搜） | E2E（P0） |
| S06-C03 | **F4b**：输入 `abc` 过滤后按 `⇧⌘⌫` | 预期：先弹确认，并且明确说明是"全部未置顶"还是"当前筛选结果"；IT 断言 Store 里被删的条数等于提示的条数（**目前直接清空全库 → 跑红**） | IT（P0，破坏性） |
| S06-C04 | 连按 `⌘⌫` 10 次 | 预期：有确认或可撤销；IT 断言每次只删焦点项，焦点移到相邻行，不会越界崩溃 | IT |
| S06-C05 | 空列表（筛选后为 0）时狂按 `⌘1…9`、`↩`、`⌘E`、`⌥P`、`Space` | 什么都不发生；不弹空编辑器、不弹空预览、不崩溃 | E2E |
| S06-C06 | 1 秒内交替 `⌥1…⌥6` 30 次 | 最终筛选和最后一次按键一致；不显示前一个筛选的残留行（reload 代次保护，`ServiceContracts.swift:1612-1660`） | E2E |
| S06-C07 | 打开 Clipboard 时，另一个 App 每 50ms 写一次剪贴板（测试脚本，结束后恢复） | 新条目追加；焦点行不跳；不重复记录；Pause 后不记录 | IT |
| S06-C08 | 多选后点 `Merge (Newline)` | IT：拼接顺序和规格一致（ascending）；单选时不显示合并条 | IT |
| S06-C09 | 拖分组条/列表浮窗的边缘，或者点浮窗之间 2pt 的缝隙 | 不应该把整组浮窗关掉（失焦误判）；点缝隙如果穿透到底下 App，面板应正常收起且不留孤立浮窗 | E2E |
| S06-C10 | 过滤 popover 打开时按 Esc | 先关 popover，不关整个面板【待验证】；F4 提到 popover 向上弹出并盖住 `All / +` 分组条 → 用 G-FRAME 检查 popover 和分组条不重叠 | E2E |
| S06-C11 | Pin 之后点别的 App | 面板保留；取消 Pin 后再点别处就收起 | E2E |

---

### S07 · Clipboard 二级：预览浮窗 / 行内编辑 / 卡片模式 / 连续粘贴队列

**真实控件**：
- 预览浮窗：文本（可选中）或图片；底栏 `<来源 App> · <类型>` + `N chars`（`:1057-1065`）。
- 行内编辑 `ClipboardInlineEditorView`：标题 `Edit Clip`，取消 / 保存。
- 卡片模式（`Card View`，`←→` 导航，第 2 个搜索面板）。
- 连续粘贴面板（`:1146-1255`）：标题 `Sequential Pasteboard`；空队列文案；`Empty Queue`；`Copy Content` / `Sequential Paste` / `Switch Mode`；`Clear`；FIFO/LIFO 和"粘贴后移除"等选项；`autoCloseWhenQueueEmpty`。

**正常用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S07-N01 | 文本行 `⌥P` / `Space` | 预览浮窗贴着列表右侧，内容完整，长文本可滚动；再按一次关闭 | E2E |
| S07-N02 | **F4 回归**：图片行 `⌥P` | 图片清晰；**底栏显示 `1001×579 · <大小>`，不是 `14 chars`** | E2E（P0） |
| S07-N03 | 文本行 `⌘E` → 改字 → 保存 | IT：库里文本更新，`kind` 按内容重新分类（颜色/链接/文本） | IT |
| S07-N04 | 切到 Card View，`←→` 导航，`↩` 粘贴 | 卡片高亮框跟随；卡片尺寸一致，文字没有溢出 | E2E（切回原模式） |
| S07-N05 | `⌘T` 打开连续粘贴 → 右键两条 `Convert to Stack Clipboard` → `Sequential Paste` | IT：按 FIFO 依次粘贴；队列空了自动关闭 | IT |
| S07-N06 | 多行文本右键 `Splitlines to Stack Clipboard` | 队列里的条数 = 非空行数，空行被丢弃 | IT |

**乱搞用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S07-C01 | **F4 回归**：图片行点 Edit 按钮 / `⌘E` | 预期：图片不能进入文本编辑器（按钮禁用，或者改为打开 Annotate）（**目前会打开 → 跑红**） | E2E（只看 AX，不保存）（P0） |
| S07-C02 | **F4 回归**：硬要对图片保存编辑 | IT：UI 不能显示被改过的文字，Store 保持不变，并给出可见错误提示（**目前 UI 乐观更新 → 跑红**） | IT（P0） |
| S07-C03 | **F4 回归**：焦点在第 1 行时，点第 3 行的预览按钮 | 预览显示第 3 行（**目前显示第 1 行 → 跑红**） | E2E（P0） |
| S07-C04 | 编辑器打开时按 `⌘⌫` / `⌘1` / `↓` | 都交给文本编辑器处理（`:1897-1899`），不能删掉记录，也不能粘贴别的行 | E2E |
| S07-C05 | 编辑器打开时按 Esc 两次 | 第 1 次关编辑器（不保存），第 2 次关面板；不残留编辑器 | E2E |
| S07-C06 | 预览打开时 `⌘⌫` 删掉焦点行，直到列表为空 | 预览跟着切到下一行；删空后预览自动关闭（`ServiceContracts.swift:1794-1797`） | IT |
| S07-C07 | 连续粘贴队列为空时狂点 `Sequential Paste` / `Empty Queue` / `Clear` | 没有副作用，不崩溃，按钮应为禁用态 | E2E |
| S07-C08 | 超大图片（8000×8000 PNG）预览 | 预览 ≤300ms 出现，不冻结主线程，内存回落 | IT |

---

### S08 · Snippets Manager（`SnippetsWindowController`，`ClipboardAndSnippetsViews.swift:2030-2640`）

**真实控件**：头部 `Oribar Snippets`、`Pin Window`、`Close (Esc)`；侧栏 `Groups`、`All Snippets`、`Custom`、新建分组、分组右键 `Delete Group`（`All` 除外）、`Import`、`Export`；搜索 `Search snippets…`；空态 `No snippets yet` / `Click + to create one`；行：关键词角标、`Disabled` 标签、右键 `Delete`；编辑区：`Title`、`Keyword (;sig)`、分组选择、内容编辑器、`Insert Dynamic Placeholder` popover（`Single-line Input`、`Multi-line Input`、`Dropdown Menu`、`Checkbox`、`Cursor Position`、`Clipboard`、`Current Date`、`Current Time`）、`Enabled` 开关、`Delete`、`Copy`、`Run & Insert`；校验错误文字；`Fill Placeholders` 弹层（`Cancel`、`Run & Insert`）；`.orisnp` 导入时 `NSAlert` 二次确认（脚本类片段导入后默认禁用，`ServiceContracts.swift:2300-2320`）。

**正常用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S08-N01 | 打开窗口 | 标题、侧栏、列表、编辑区完整；G-FRAME；Esc 关闭 | E2E |
| S08-N02 | 搜索框输入已存在的关键词 | 列表实时过滤；无结果时显示空态 | E2E |
| S08-N03 | `+` 新建 → 填 Title/Keyword/内容 → 切换 Enabled | IT：持久化，重开后还在 | IT |
| S08-N04 | 插入 `{clipboard}`、`{date}`、`{input:Name}` → `Run & Insert` | 出现 `Fill Placeholders` 弹层，填好后插入的文字正确 | IT |
| S08-N05 | 新建分组 → 拖或指定片段进分组 | 分组计数和列表一致 | IT |
| S08-N06 | `Export` 再 `Import` 同一个 `.orisnp` | 导入前有 NSAlert 写明数量；ID 冲突时复制，不覆盖 | IT |
| S08-N07 | `Copy` | IT：剪贴板是原始内容（占位符不展开） | IT |

**乱搞用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S08-C01 | Title 和内容都清空 | 显示 `Snippet title and content cannot both be empty.`，不保存（`ServiceContracts.swift:1953-1960`） | IT |
| S08-C02 | 两个片段用同一个 Keyword `;sig` | 【待验证】预期有冲突提示；IT 断言触发时不会两个都插入 | IT |
| S08-C03 | 误点 `Delete`（编辑区）/ 右键 `Delete Group` | 预期：有确认或可撤销（**代码里都是立即删除 → 跑红**）；删分组后片段回到 `All`（`:1924-1938`） | IT |
| S08-C04 | `Fill Placeholders` 弹层里按 Esc / `Cancel` | 什么都不插入，不残留弹层 | E2E（不真正插入） |
| S08-C05 | 导入被篡改的 `.orisnp`（坏 JSON、10 万条、带脚本） | 坏文件给出错误 NSAlert；超大文件不卡死；脚本类片段导入后为 `Disabled` | IT |
| S08-C06 | 编辑中快速切换选中的片段 20 次 | 每个片段内容都不会串到另一个里（持久化队列 `enqueuePersistence` 竞态） | IT |
| S08-C07 | 内容里有 `{` 但没有闭合 / `{input:}` / 嵌套 `{date:{x}}` | 原样输出或给出明确错误，不崩溃 | IT |

---

### S09 · Oribar Translate（`TranslateWindowController`，`TranslateAndAIChatAndNotesViews.swift:9-450`）

**真实控件**：标题 `Oribar Translate` + 翻译中 spinner；`History (↑ / ↓)` → popover `Recent Translations` / `No history yet`；`Translate Settings`（齿轮）；`Pin Window`；源文本编辑器（**没有占位提示**）；`N/150` 计数；清空 🗑、朗读 🔊、复制 📋；`Translate` 按钮；源语言下拉（含 `Auto Detect` 共 10 种）、互换 ⇄、目标语言下拉；引擎卡片：图标 + 引擎名、`Read Aloud (⌥N)`、`Copy (⌘N)` / `Copied`、`Case ▾` 菜单（标识符命名风格）、折叠箭头；卡片内容是 Markdown 渲染或红色错误文字。

**正常用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S09-N01 | **F1 回归**：`oribar://translate` | G-FRAME：窗口顶部和所有 AX 子元素都在屏幕可见区内，距离菜单栏 ≥8pt；**G-FOCUS：输入框 `AXFocused=true`**；有占位提示 | E2E（P0） |
| S09-N02 | `oribar://translate?q=hello` | 自动翻译；卡片高度自适应，窗口向下长，顶部固定 | E2E |
| S09-N03 | 输入中文 → `Translate` | 启用的引擎各出一张卡；`Auto Detect` 正确 | E2E（会联网，报告要写调用次数和花费） |
| S09-N04 | 点 ⇄ | 源和目标互换；源为 `Auto Detect` 时有合理处理（不能把目标设成 Auto） | E2E |
| S09-N05 | Markdown 源（`**bold**`、列表、代码块） | 卡片保留格式（自测图 11） | E2E |
| S09-N06 | 打开 History popover，点一条历史 | 回填源文本，重新翻译，popover 关闭 | E2E |
| S09-N07 | 卡片 `Case ▾` → camelCase | IT：剪贴板内容格式正确，按钮短暂显示 `Copied` | IT（写剪贴板） |

**乱搞用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S09-C01 | 打开后**不点击直接打字** `abc` | 文字进入输入框（F1 焦点回归） | E2E（P0） |
| S09-C02 | 粘贴 2,000 字 | **计数显示 `2000/150` 却不限制**（F1⑤）→ 预期：要么真的限制，要么去掉 `/150`；窗口高度不超过 80% 可见区 | E2E |
| S09-C03 | 翻译中连点 `Translate` 10 次 | 只保留最后一次的结果；卡片不重复叠加；spinner 最终停止 | E2E |
| S09-C04 | 断网时翻译 | 每张卡显示本地化的红色错误，不能永远转圈 | E2E（可选，或 IT 用 mock） |
| S09-C05 | 空输入点 `Translate` / 🔊 / 📋 | 不发请求、不朗读空字符串、**不清空系统剪贴板**（📋 会 `clearContents()` 后写空串 → 预期空时禁用） | E2E（G-ZERO） |
| S09-C06 | History popover 打开时按 Esc | 先关 popover，不关窗口【待验证】 | E2E |
| S09-C07 | 未 Pin 时点击别的 App；Pin 时同样操作 | 未 Pin 关闭；Pin 保留；重开时内容符合规格（保留或清空，二选一写进规格） | E2E |
| S09-C08 | 结果很长导致窗口变高后，再清空 🗑 | 窗口高度收回初始值，顶部位置不动，不越出屏幕 | E2E |

---

### S10 · Oribar Notes（`NotesWindowController`，`TranslateAndAIChatAndNotesViews.swift:848-1102`）

**真实控件**：侧栏开关；标题 `Oribar Notes`；搜索 `Search`；`New Note` +；`Preview Markdown` 👁；`Pin Window`；侧栏笔记行（置顶图标、标题、时间），右键 `Pin Note`/`Unpin Note`、`Delete`；编辑器；底栏 `N chars`、`Pin Note`/`Unpin`、`Copy MD`、`Delete`（红色，没有确认）；空态 `No Note Selected` + `New Note`。

**正常用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S10-N01 | `oribar://notes` | 居中 480×360；G-FRAME；G-FOCUS【待验证：`show()` 同样没调用 focus】 | E2E |
| S10-N02 | 侧栏开关 | 侧栏收起后编辑区占满宽度 | E2E |
| S10-N03 | 新建 → 输入 `# Title\n- a` → 👁 | 预览渲染标题和列表；字数实时更新 | IT（写库） |
| S10-N04 | 搜索关键词 | 侧栏按标题和正文过滤 | E2E（只读） |
| S10-N05 | 右键 `Pin Note` | 置顶笔记排到最前，带 📌 | IT |
| S10-N06 | `Copy MD` | IT：剪贴板内容等于 markdownBody | IT |

**乱搞用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S10-C01 | 搜索无结果 | 侧栏显示空态（**目前和 Clipboard 一样是空白 → 待验证**）；编辑区**不能继续显示一条已经被过滤掉的笔记**还假装是选中状态 | E2E |
| S10-C02 | 误点 `Delete` | 预期：有确认或可撤销（**代码里立即删除 → 跑红**） | IT |
| S10-C03 | 1 秒内点 `New Note` 20 次 | 预期：不生成 20 条空白笔记（或者空白笔记离开时自动清理） | IT |
| S10-C04 | 预览模式下直接打字 | 不能修改内容，也不报错；切回编辑后光标位置合理 | E2E |
| S10-C05 | 编辑大文本（1MB）时连续输入 | 输入延迟 ≤50ms，没有每个字都整库写一次导致卡顿 | IT |
| S10-C06 | 编辑中让窗口失焦（未 Pin） | 窗口关闭，**正在输入的内容已经保存** | IT |

---

### S11 · GPT AI Chat（`AIChatWindowController`，`TranslateAndAIChatAndNotesViews.swift:454-846`）

**真实控件**：侧栏 `AI Roles` + `+`（新建 `New Role`，没有删除/重命名入口）；角色行（图标、名称、`⌘1…⌘9` 标签）；底部 `Set API Key` / 提供商名（橙点/绿点 + 🔑）；聊天头：角色名、**模型下拉**、`Export Markdown`（写剪贴板，没有反馈）、`Clear Chat`（没有确认）、Pin；无密钥时显示 `Configure AI Provider Key` 卡片 + `Configure API Key`；消息气泡、`Thinking Process` 折叠；输入框 `Ask anything… (↩ Send, ⌘↩ New Line)`；动态提示 `↩ Send Message · ⌘↩ New Line` / `↩ Paste Last Reply…` / `↩ Stop Streaming`；按钮 `Send` / `Stop` / `Paste Reply`；弹层 `AI Provider Setup`：`Provider Name`、`Base URL`、`API Key`（明文）、`Use DeepSeek Preset`、`Cancel`、`Save`。

**正常用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S11-N01 | `oribar://ai` | 680×520 居中；G-FOCUS 在输入框；**当前角色行有高亮**（F3） | E2E（P0） |
| S11-N02 | 点第 2 个角色 | 高亮移到第 2 行；头部角色名更新 | E2E（P0） |
| S11-N03 | 按 `⌘3` | 切到第 3 个角色（**目前没有按键处理 → 跑红**） | E2E（P0） |
| S11-N04 | 无密钥 → `Configure API Key` | 弹层**不透明**（G-PIXEL：弹层内采样像素不能透出底层文字），焦点在第一个输入框，底层光标不闪 | E2E（P0） |
| S11-N05 | 有密钥（IT mock 流式服务）→ 发送 → 流式过程中点 `Stop` | 停止后不再追加 token；按钮恢复 `Send`；`Thinking Process` 可展开 | IT |
| S11-N06 | 草稿为空且有回复时按 `↩` | 执行 `Paste Reply`；IT 断言粘贴内容 = 最后一条回复 | IT |

**乱搞用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S11-C01 | **F3**：弹层里点 `Use DeepSeek Preset` → `Cancel` | 预期：provider/baseURL/model 全部回滚（**目前模型已经变成 deepseek-reasoner → 跑红**） | IT（P0） |
| S11-C02 | **F3**：弹层打开时直接敲键盘 | 字符只能进弹层输入框，不能进底层输入框 | E2E |
| S11-C03 | 弹层打开时点遮罩空白处 / Esc | 弹层关闭（`:476`、`:829`），窗口保留；再按一次 Esc 关闭窗口 | E2E |
| S11-C04 | `API Key` 输入 `sk-test-123` | 预期显示为掩码（**目前明文 → 跑红**）；IT 断言保存后不会写进普通 config.json 明文（【待验证】存储位置） | IT |
| S11-C05 | 无密钥时连按 `↩` 10 次（草稿 `hello`） | 弹出配置提示一次，不重复堆叠；窗口不卡死（现有脚本已覆盖 no-key send） | E2E |
| S11-C06 | 误点 `Clear Chat` | 预期：有确认或可撤销 | IT |
| S11-C07 | 点 `Export Markdown` | IT：剪贴板 Markdown 正确；预期有 Toast 反馈（**目前没有任何反馈**） | IT |
| S11-C08 | 连点 `+` 新建 10 个 `New Role` | 预期：有重命名/删除入口，重启后状态符合规格（**目前只能加不能删**） | IT |
| S11-C09 | 输入草稿 `hello` → 关窗 → 重开 | 符合规格（保留并有清空入口，或清空），**不能在别的入口（比如 `oribar://ai?q=xx`）里和新 prompt 拼在一起** | E2E |
| S11-C10 | 流式回复中关闭窗口再打开 | 流不会卡死；Stop 状态正确；不会出现两个流同时写一条消息 | IT |

---

### S12 · Oribar Settings 全部 8 个 Tab（`SettingsWindowController`，`SettingsViews.swift`）

**真实控件**：
- **General**：`Launch Hotkey`（录制按钮 + 预设）、`Screenshot Hotkey`、`All Hotkeys →`、`Launch at Login`、`Permissions`（`Accessibility` / `Screen Recording` / `Full Disk Access` 药丸，点击打开系统设置）、`Force English IME`、`Hide Menubar Icon`、`Alignment Drag Guides`、`Retain Query (sec)`、`Auto-Grab Clipboard (s)`、`Language`、`Config Backup`：`Export .oriconfs` / `Import .oriconfs`。
- **Search**：子侧栏 `Document Search` / `App Search` / `Search Exclusions`（**默认停在第 3 项**）；`Default Search Mode`（Apps First / Documents First / Hybrid）、`Max Results`、`Bookmark Direct Search`、`Open Tab Direct Search`、`Indexed File Scopes`、`Fuzzy App Search`、`Application Search Paths (N)`、`Exclude by Path / Suffix / Folder Name`。
- **Hotkeys**：搜索 `Search apps, extensions, files, folders & aliases…`；表头 `Name / Category / Alias / Open/Run / Enter Ext`；`Global Feature Hotkeys`（Launch Search、Screenshot & Annotate、Screen Recording、Toggle Drag Shelf、Clipboard History、OCR / QR、Screenshot Translate、Input Translate、New Snippet、GPT AI Chat、Quick Notes、App Menu Search）；录制状态 `Press keys… (Esc)`。
- **Clipboard**：`Clipboard Hotkey`、`Default View Mode`、`Capacity Limit`（500/1000/2000/Unlimited）、`Retention Days`（只读）、`Default Paste Plain Text`、`Preserve Filter`、`Single-Click Paste`、`Ignored Apps`（只读列表，**没有增删**）。
- **Snippets**：`New Snippet Hotkey`、`Open Snippets Window`、`Import .orisnp` / `Export .orisnp`、`Placeholder Tokens`。
- **Extensions**（8 个子项）：`GPT AI`（AI Chat Hotkey、Default Model）、`Translate & OCR`（Input Translate / Screenshot Translate / OCR / QR 热键、`OCR Silent Mode`、`QR Auto Open URL`、`Active Translate Engines (N)` Enabled/Disabled）、`Screenshot`（截图/录屏热键、`Double-Click Action`：Copy to Clipboard / Save to File / Pin to Screen、`Save Format`、`Quality`、`Filename Template`、`1px Image Border`、`Shutter Sound`）、`Direct Links`、`System Commands`（`Terminal Prefix >`）、`Window Management`（`Window Gap (H / V)`、`Screen Edge Gap (H / V)`）、`Finder Context Menu`（Oribar Actions / Finder Actions / New File Templates）、`Drag Shelf`（Off/Regular/Mini/Hanging，绳子样式 Classic/Candy Cane/Christmas Lights/Snow、`Toggle Shortcut`）。
- **Appearance**：`Theme Style`（Glass/Classic）、`Default Themes`、`PRO Themes`、`App Icon`、`Minimal Mode`、`Window Position`（Centered/Top Left/Remember Last）。
- **Usage & About**：`Usage Milestone N+ Launches`、`Hide Medal`、`Activity Heatmap`、版本卡片、**`Reset Defaults`**。
- 窗口：`.titled + .closable + .miniaturizable`，`⌘W` 关闭（`SettingsWindow.performKeyEquivalent`）。

**正常用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S12-N01 | 逐个点击 8 个 Tab（偏左 15% 的位置） | 每个都能切换，内容 G-FRAME 不越界；`⌘W` 关闭（实测已通过） | E2E |
| S12-N02 | **F5 回归**：打开 Search Tab | 默认选中 `Document Search`（**目前是 Exclusions → 跑红**） | E2E（P0） |
| S12-N03 | **F5 回归**：Clipboard Tab 滚动到底 | `Ignored Apps` 完整可见，有 `+`/`−`（**目前没有 → 跑红**）；滚动区底部留白 ≥12pt | E2E（P0） |
| S12-N04 | General 权限药丸 | 状态和 `AXIsProcessTrusted` / `CGPreflightScreenCaptureAccess` 一致（已授权显示 `✓`，未授权显示 `!`）；点击打开对应的系统设置页面（E2E 打开后要关掉系统设置） | E2E |
| S12-N05 | Hotkeys Tab 点录制 → 按 `Esc` | 退出录制，热键不变（G-ZERO） | E2E |
| S12-N06 | Extensions 8 个子项逐个点 | 详情面板切换正确，滚动可达 | E2E |
| S12-N07 | Appearance 切主题 Glass ↔ Classic | 所有已打开窗口实时换肤；**E2E 结束时恢复并比对 config hash** | E2E（自清理） |
| S12-N08 | `Export .oriconfs` → `Import` 同一文件 | IT：导入前后快照相同 | IT |
| S12-N09 | 修改 `Retain Query`、`Max Results` 后立即在 Launcher 验证 | 新值立即生效，不需要重启 | IT |

**乱搞用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S12-C01 | **F5**：点 `Reset Defaults` | 预期：弹出确认，写明会重置哪些内容，并提供 Cancel（**目前单击直接覆盖 config.json → 跑红**）；IT 断言点 Cancel 后 config 字节不变；**真机 E2E 永远不点这个按钮** | IT（P0，破坏性） |
| S12-C02 | `resetToDefaults` 写盘失败（只读目录） | 预期：显示错误；**目前 `try?` 静默吞掉** | IT |
| S12-C03 | 热键录制时按一个已被系统占用的组合（`⌘Space`）或与其他功能冲突的组合 | 给出冲突提示，不能两个功能抢同一个热键 | IT |
| S12-C04 | 热键录制时只按修饰键（`⌘⌥`）然后松开 | 不保存无效热键，保持录制状态或恢复原值 | IT |
| S12-C05 | `Capacity Limit` 从 Unlimited 改成 500（库里有 3000 条） | 预期：提示会删除 2500 条旧记录【待验证裁剪时机】；IT 断言置顶项不会被删 | IT（破坏性） |
| S12-C06 | 打开 `Hide Menubar Icon` + 把 Launch Hotkey 改成空 | 预期：阻止进入"没有任何入口"的状态 | IT |
| S12-C07 | 导入坏的 `.oriconfs`（截断 JSON、未知字段、10MB） | 报错，原配置不变 | IT |
| S12-C08 | Settings 打开时，在 Launcher 里 `⌘,` 再次打开 | 不新建第二个窗口，只把原窗口切到前台 | E2E |
| S12-C09 | 快速来回点 8 个 Tab 50 次 | 不卡顿，不残留上一个 Tab 的 popover（比如热键预设菜单） | E2E |
| S12-C10 | Usage & About：新用户（usageStats 为空） | 热力图显示全空，**不能显示 `(week*3+day*5)%9` 生成的假活跃度**（**目前会 → 跑红**） | IT |

---

### S13 · 截图 / 桌面浮层全家桶

**真实控件**：
- **选区覆盖层**：顶部模式切换（`Screenshot` / `Record`，OCR/翻译模式下隐藏）、引导文字（`:257-298`）、8 个缩放手柄、放大镜、`R` 恢复上次选区、`C` 复制颜色、`⌥` 切换颜色格式、单击选窗口（`Click to select window`）、`Switch to Screen Recording`。
- **标注工具栏**（源码 `:1194-1298`）：15 个工具 `Rectangle`、`Ellipse`、`Line`、`Arrow`、`Pen`、`Callout`、`Text`（`Enter text…`）、`Step Counter`、`Mosaic / Blur`、`Eraser (Click annotation)`、`Highlighter`、`Watermark`、`Beautify Frame`（`Padding`/`Radius` 滑块）、`Recognize Text (OCR)`、`Remove Background`；动作 `Undo (⌘Z)`、`Pin to Screen`、`Save to File (⌘S)`、`Cancel (Esc)`、`Copy to Clipboard & Finish (Enter)`。（实拍数到 18 个按钮，和源码的 20 个入口有出入 → S13-N02 用 AX 精确核对）
- **抠图窗**：`Drag slider to compare`、`Close`、`Save PNG`、`Copy Cutout`。
- **OCR 结果窗**：`Oribar Text Recognition`、`Format ▾`、`Original Text`、`Copy as`、`Pin OCR Result`、`Close (Esc)`、`Recognizing text…`、`Translate`、`Copy`/`Copied`。
- **截图翻译窗**：`Screenshot Translate`、`Image Overlay` / `Side-by-Side Text`、`Close (Esc)`、`Translating screenshot…`。
- **录屏条**：`Switch to Screenshot Mode`、`MP4` / `GIF`、`Record System Audio`、`Record Microphone`、`Click Ring Animation`、`Show Keystroke HUD`、`Cancel (Esc)`、`Record` / `Start Recording Selection (Enter)`；录制中 HUD `Stop` / `Stop Recording & Save`；完成窗 `Recording Saved`、`Reveal`、`Save As…`、`Open`、`Copy File`。
- **贴图浮窗** `PinImageWindowController`（`:2729`）；**Drag Shelf** `DragShelfWindowController`（`:2754`）：`Expand Drag Shelf`、`Drag Shelf`、`Clear`、`Hide Drag Shelf (⇧⌘D)`、`Drop files or captures here`，Clothesline 晾衣绳模式。
- **首次引导** `OnboardingWindowController`：`Welcome to Oribar`、3 张权限卡片（Accessibility / Screen Recording / Full Disk Access）、刷新、`Launch anytime with <热键>`、`Get Started`。

**正常用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S13-N01 | `oribar://screenshot` → 拖 `(420,300)->(920,620)` | 选区 `500 × 320`，尺寸标签正确，工具栏完整（实测已通过） | E2E |
| S13-N02 | 逐个点 15 个工具，每个画一笔，然后 `⌘Z` 撤销到 0 | AX 能拿到全部按钮且 tooltip 完整；每个工具都留下可见笔迹；撤销栈清空；最后 `Esc` → `rem=0` | E2E（不点 Copy/Save） |
| S13-N03 | 选区后按 `Enter` | IT：剪贴板是 PNG，尺寸 = 选区 × backingScale | IT（写剪贴板） |
| S13-N04 | 选区后 `Pin to Screen` | 贴图浮窗出现在选区位置，可拖动，Esc/双击关闭 | E2E（关闭后 G-LEAK） |
| S13-N05 | **F8 修正版断言**：`oribar://ocr` → 拖一块有文字的区域（选驱动脚本自己打开的、写着 `ORIBAR-OCR-0042` 的 TextEdit 测试文档） | ① 1.0s 内 `CGWindowListCopyWindowInfo` 里出现 Oribar 新窗口，且 `kCGWindowSharingState == 0`、尺寸 520×360；② AX 读到标题 `Oribar Text Recognition`，`Original Text` 区域包含 `ORIBAR-OCR-0042`；③ `Recognizing text…` 在 3s 内消失；④ **不依赖 screencapture 像素**（拍不到是设计如此），报告里这一步的截图标成 `MANUAL_VERIFY (sharingType=.none)` | E2E（P0） |
| S13-N06 | `oribar://screenshot-translate` → 同一块区域 | 同上，标题 `Screenshot Translate`，`Translating screenshot…` 最终消失，卡片里有译文；在 `Image Overlay` / `Side-by-Side Text` 之间切换 | E2E（会联网时记录花费） |
| S13-N07 | 工具栏 `Remove Background` | 抠图窗出现；滑块对比；`Close` 释放图片 | E2E（不点 Copy/Save） |
| S13-N08 | `oribar://record` → 拖选区 → 录制条完整 → `Esc` | 实测已通过；红色虚线选区 500×320 | E2E |
| S13-N09 | 录制 2 秒 GIF → `Stop` | IT 或沙箱目录：文件生成，帧数 > 0，完成窗 4 个按钮可用 | IT（写文件，用临时目录） |
| S13-N10 | `oribar://shelf` ×2；拖一个测试文件进去 → `Clear` | 拖放架显示/隐藏；文件出现；Clear 后清空；`⇧⌘D` 隐藏 | E2E（测试文件在临时目录） |
| S13-N11 | 引导页（IT 里强制首次启动） | 3 张权限卡片状态正确；`Get Started` 关闭窗口并写入"已完成引导" | IT |

**乱搞用例**

| ID | 操作 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| S13-C01 | **F8**：OCR 结果窗出现后，驱动脚本执行任何会抢焦点的操作（比如 `osascript` 激活 Terminal） | 当前行为：窗口立刻 dismiss（`onResignKeyCallback`）。规格要二选一：OCR 结果窗失焦后是否应该保留？**测试驱动必须避免抢焦点，否则 `wins` 会误判** | E2E |
| S13-C02 | **F8**：OCR 模式在拖拽结束前按 Esc | 不弹结果窗，覆盖层消失，`rem=0` | E2E |
| S13-C03 | OCR 模式只单击（位移 <4pt）在空桌面上 | 没有窗口时 selectionRect 归零，不确认；单击在窗口上时以整个窗口为选区确认 | E2E |
| S13-C04 | OCR 模式拖出 3×3 的小框 | 小于 8pt 不确认（`:486`），仍停在选区阶段 | E2E |
| S13-C05 | 识别中（`Recognizing text…`）再次 `oribar://ocr` | 旧任务被取消（captureSessionGeneration 保护），新会话干净；结果窗里不会出现上一轮的文字 | E2E |
| S13-C06 | 开启 `OCR Silent Mode` 后 OCR | IT：识别文字写入剪贴板；**真机 E2E 不开这个设置**（会污染剪贴板） | IT |
| S13-C07 | 开启 `QR Auto Open URL`，扫一个 `file:///etc/passwd` 或 `javascript:` 二维码 | 被 `isSafeAutoOpenQRURL` 拦截并提示 `Blocked unsafe QR URL scheme` | IT |
| S13-C08 | 截图选区时连按 `R` / `C` / `⌥` 20 次 | 恢复的是上次的选区；C 复制颜色只在 IT 验证；`⌥` 循环切换格式标签 | E2E（不按 C）+IT |
| S13-C09 | 标注时疯狂 `⌘Z` 50 次（比实际笔数多） | 停在 0，不崩溃 | E2E |
| S13-C10 | 录制中再次 `oribar://record` | 停止当前录制（`beginRegionCapture` 开头），不会同时开两个录制 | IT |
| S13-C11 | 录制中按 `Esc` / 点菜单栏 / 锁屏 | 有明确的"保存还是丢弃"行为；锁屏时 `lockedDisplayCaptureMessage` 提示 | MANUAL |
| S13-C12 | 屏幕录制权限被撤销后 `oribar://screenshot` | 弹出 `Screen Recording Permission Required` NSAlert（`ExtensionsAndCaptureAdapters.swift:1388-1410`），`Cancel` 后无残留 | IT（`suppressPermissionAlertForTesting`）/MANUAL |
| S13-C13 | 外接显示器：鼠标在副屏时 `oribar://ocr` | 覆盖层出现在鼠标所在屏；**结果窗目前在 `NSScreen.main` 正中**（`:1737-1740`）→ 预期在选区所在屏 | MANUAL |
| S13-C14 | 引导页点左上角红色关闭，而不是 `Get Started` | 下次启动的行为符合规格（再次出现或视为完成，不能两边都不是） | IT |
| S13-C15 | 贴图浮窗连续贴 20 张 | 每张都能独立关闭，内存随关闭回落 | E2E |

---

## 第四部分：不在 13 个界面里但必须覆盖的控制器

源码里全部 `WindowController` / `Controller`（`grep "public final class .*Controller" Sources/OribarUI`）：
`LauncherPanelController`、`ClipboardWindowController`、`SnippetsWindowController`、`TranslateWindowController`、`AIChatWindowController`、`NotesWindowController`、`SettingsWindowController`、`OnboardingWindowController`、`MenuBarController`、`PinImageWindowController`、`DragShelfWindowController`、**`ToastHUDController`**（`OribarUIModule.swift:503`）。另外 `AppContainer` 里还有 `keyboardCleanWindow`，`CaptureAdapter` 里还有 overlay / annotator / ocr / translate / recorder / HUD / border / completion / removeBg 等面板。

| ID | 用例 | 通过标准 | 层级 |
| --- | --- | --- | --- |
| X-01 | ToastHUD：连续触发 10 条（比如快速切 Clipboard 筛选的错误提示） | 不叠成一摞，自动消失，不抢焦点，不算进 G-LEAK 的永久残留 | E2E |
| X-02 | 所有浮窗同时打开（Launcher Pin + Clipboard Pin + Translate Pin + AI Pin + Notes Pin），然后按 Esc | 只关闭 key window；其他 Pin 的窗口保留；最后逐个关闭，G-LEAK 回到基线 | E2E |
| X-03 | 任意浮窗打开时切换 Space / 全屏 App | `.canJoinAllSpaces`：跟随过去，不会留在旧 Space 无法关闭 | MANUAL |
| X-04 | 深色 / 浅色系统外观切换 | 所有打开的窗口实时 `syncAppearance` | E2E |

---

## 第五部分：分阶段升级 `scripts/run_live_e2e.sh` 的计划

> 前提：遵守仓库 `AGENTS.md`：新 Bug 先在有 Bug 的 commit 上**跑红**，登记 `docs/bugs/BUG_CATALOG.yaml`（`buggy_commit` + `expected_failure_pattern`），修复后再跑绿；改了测试脚本必须跑 `python3 scripts/verify_test_catches_bugs.py`；同一个问题最多 3 轮，不放宽断言。

### Phase 0 · 测试基础设施（先做，否则后面的用例都不可信）

1. **零污染快照扩展**：在 `hash_or_missing()` 基础上增加 Clipboard / Notes / Snippets 的 SQLite 文件、`customWindowLayouts` 等的 hash；`NSPasteboard.general` 记录 `changeCount` + 全部 type 的数据（不只是 string），结束时逐字节恢复并断言。
2. **窗口探针升级**：`wins` 统计改成 `CGWindowListCopyWindowInfo` + AX 双通道，每个窗口输出 `{title, frame, layer, sharingState}`；报告里对 `sharingState == 0` 的窗口自动标 `MANUAL_VERIFY(sharingType=.none)`，**解决 F8 的"拍不到 = 没有"误判**。
3. **焦点纪律**：驱动脚本禁止在断言窗口期内激活其他 App（`osascript`、`open -a`）；需要测试文档时，在测试开始前统一打开，结束后关闭。
4. **通用断言库**：在 driver.swift 里实现 G-FRAME / G-FOCUS / G-FRESH / G-LEAK / G-ZERO / G-PERF / G-TEXT / G-ESC 这些函数，每个失败信息里带 AX dump。
5. **夹具**：`$TMP_DIR/fixtures/`（10 万文件目录、符号链接环、PNG/PDF、写着 `ORIBAR-OCR-0042` 的 TextEdit 文档），全部在 `cleanup()` 里删除。

### Phase 1 · P0 回归（F1–F8 先跑红再修）

| 顺序 | 用例 | 现在应该是 | catalog 建议 `expected_failure_pattern` |
| --- | --- | --- | --- |
| 1 | S09-N01 / S09-C01（Translate 越界 + 焦点） | 红 | `Translate (header AX child above window top|text area not focused)` |
| 2 | S02-C01 / S02-C02（Launcher 旧结果） | 红 | `Launcher showed stale row .* for query` |
| 3 | S02-C07 / S02-C08 / S05-N01（元数据模式卡住 → JSON `{`） | 红 | `JSON preview truncated|metadata mode leaked` |
| 4 | S06-C01 / S06-C02 / S07-N02 / S07-C01 / S07-C03（Clipboard 空态 / 搜索 / 字数 / 编辑 / 预览错行） | 红 | `Clipboard (empty state missing|image summary not searchable|image footer shows chars|image opened text editor|preview shows wrong row)` |
| 5 | S11-N01 / S11-N03 / S11-N04（AI 角色高亮 / ⌘N / 弹层透字） | 红 | `AI (role highlight missing|cmd-number role switch ignored|setup sheet translucent)` |
| 6 | S12-N02 / S12-N03（Search 默认子页 / Ignored Apps） | 红 | `Settings (search subtab default|ignored apps not editable)` |
| 7 | S13-N05 / S13-N06（OCR / 翻译结果窗：CGWindowList + AX） | 修完探针后**应该是绿**（如果是红，说明 F8 不只是拍不到，而是真的没出现，要另立 Bug） | `OCR result window not present in CGWindowList` |

破坏性的 P0（S06-C03 `⇧⌘⌫`、S12-C01 `Reset Defaults`、S04-C02/C03 `Save & Apply`、S05-C01 确认穿透、S11-C01 Cancel 不回滚）**全部写进 `Tests/OribarAppTests`**，用临时 `SettingsStore`、临时 SQLite、mock 系统命令执行器，**绝不在真机上执行**。

### Phase 2 · 各屏正常流冒烟（每屏 3–5 条 N 用例）

S01–S13 的 N 用例中标 **E2E** 的，按界面拆成 `phase2_<screen>()` 函数；每个函数自带开始/结束的 G-LEAK 和 G-ZERO；任一函数失败不影响后面的函数执行，但最终结果 = FAIL。

### Phase 3 · 乱搞用例（E2E 部分）

连点、狂按、修饰键竞态、焦点抢夺、边缘点击、中途取消：S01-C01/C02、S02-C05/C06/C09/C10、S03-C01–C04、S06-C05/C06/C09/C10、S07-C04/C05/C07、S09-C03/C05/C06/C08、S12-C08/C09、S13-C02–C05/C09/C15。每条记录耗时和 G-PERF 指标。

### Phase 4 · 进程内黑盒集成（IT）

所有标 **IT** 的用例：
- 用真实的 `LauncherViewModel` / `ClipboardViewModel` / `SnippetsViewModel` / `AIChatViewModel` / `CaptureAdapter`，注入临时存储和 mock 服务；
- 断言"用户可见输出"（ViewModel 的 published 状态、渲染出的 NSHostingView AX 树、临时剪贴板内容），**不断言私有实现细节**；
- 每条 IT 都要能在 `buggy_commit` 上跑红（满足回放门禁）。

### Phase 5 · 打开硬门禁

真机在解锁状态下全量 PASS 一次后，把 `.githooks/pre-push` 里的 `ORIBAR_ENFORCE_LIVE_E2E_GATE:-0` 改成 `:-1`。若测试机 Accessibility 未授权（F6），窗口管理和跨 App 粘贴相关步骤会报 `BLOCKED`；**需要维护者授权之后才能得到完整的 PASS**。

### 报告要求（沿用现有 `qa-reports/` 格式）

每个用例一行：ID、状态（PASS/FAIL/BLOCKED/MANUAL_VERIFY）、耗时、截图（`sharingType=.none` 的窗口附 AX dump 代替截图）、网络调用次数和花费（翻译/AI；AI 无密钥时为 $0）。

---

## 附：用例统计

| 界面 | 正常 N | 乱搞 C |
| --- | --- | --- |
| S01 菜单栏 | 5 | 5 |
| S02 Launcher 主搜索 | 11 | 12 |
| S03 文件导航 | 5 | 6 |
| S04 窗口管理 | 5 | 8 |
| S05 DevTools/终端/系统命令/清洁 | 7 | 10 |
| S06 Clipboard 主界面 | 9 | 11 |
| S07 Clipboard 二级 | 6 | 8 |
| S08 Snippets | 7 | 7 |
| S09 Translate | 7 | 8 |
| S10 Notes | 6 | 6 |
| S11 AI Chat | 6 | 10 |
| S12 Settings | 9 | 10 |
| S13 截图/浮层 | 11 | 15 |
| **合计** | **94** | **116** |
| 附加 X 用例 | 4 | — |
