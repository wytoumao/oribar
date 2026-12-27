#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_PATH="/Applications/Oribar.app"
CONFIG_FILE="$HOME/Library/Application Support/Oribar/config.json"
CLIPBOARD_DB="$HOME/Library/Application Support/Oribar/Databases/oribar.sqlite3"
PLIST_ORIBAR="$HOME/Library/Preferences/io.oribar.app.plist"

SHORT_SHA="$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo 'nogit')"
RUN_DIR="${ORIBAR_QA_RUN_DIR:-$REPO_DIR/qa-reports/$(date +%Y%m%d_%H%M%S)_${SHORT_SHA}_live-e2e}"
SHOTS_DIR="$RUN_DIR/screenshots"
mkdir -p "$SHOTS_DIR"

TMP_DIR="$(mktemp -d /tmp/oribar_live_e2e.XXXXXX)"
CAFFEINATE_PID=""
PERF_MON_PID=""
PERF_BASE_START=""
PERF_BASE_END=""
PERF_COOL_START=""
PERF_COOL_END=""
PERF_ANALYZED=0
T_START="$(python3 -c 'import time; print(f"{time.monotonic():.3f}")')"

hash_or_missing() {
    local p="$1"
    if [[ -f "$p" ]]; then
        shasum -a 256 "$p" | awk '{print $1}'
    else
        echo "MISSING"
    fi
}

# Read-only digest of clipboard history identity: (id, updated_at, last_used_at) only, never content.
# Any deleted / modified / added row during the run flips the digest (H7/H10: the previous audit
# silently hard-deleted a real clipboard row while claiming "zero pollution").
clipboard_rows_digest() {
    if [[ ! -f "$CLIPBOARD_DB" ]] || ! command -v sqlite3 >/dev/null 2>&1; then
        echo "MISSING"
        return 0
    fi
    local out
    if ! out="$(sqlite3 -readonly -cmd ".timeout 3000" "file:${CLIPBOARD_DB}?mode=ro" \
        "SELECT id || '|' || updated_at || '|' || last_used_at FROM clipboard_items ORDER BY id;" 2>/dev/null)"; then
        echo "SQLITE_ERROR"
        return 0
    fi
    printf '%s\n' "$out" | shasum -a 256 | awk '{print $1}'
}

# Snapshot / restore / hash EVERY pasteboard item and type (binary), not just the plain string.
pasteboard_tool() {
    local mode="$1"
    local file="$2"
    swift - "$mode" "$file" <<'SWIFT'
import AppKit
import CryptoKit
import Foundation

let mode = CommandLine.arguments[1]
let path = CommandLine.arguments[2]
let pb = NSPasteboard.general

func snapshot() -> [[String: Data]] {
    (pb.pasteboardItems ?? []).map { item in
        var dict: [String: Data] = [:]
        for type in item.types {
            if let data = item.data(forType: type) { dict[type.rawValue] = data }
        }
        return dict
    }
}

func digest(_ items: [[String: Data]]) -> String {
    var hasher = SHA256()
    for item in items {
        for key in item.keys.sorted() {
            hasher.update(data: Data(key.utf8))
            hasher.update(data: item[key] ?? Data())
        }
        hasher.update(data: Data("|item|".utf8))
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

switch mode {
case "save":
    let items = snapshot()
    let data = try PropertyListSerialization.data(fromPropertyList: items, format: .binary, options: 0)
    try data.write(to: URL(fileURLWithPath: path))
    print(digest(items))
case "hash":
    print(digest(snapshot()))
case "restore":
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    let items = (try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [[String: Data]]) ?? []
    if digest(snapshot()) == digest(items) { print(digest(items)); exit(0) }
    pb.clearContents()
    let restored: [NSPasteboardItem] = items.map { dict in
        let item = NSPasteboardItem()
        for (type, value) in dict { item.setData(value, forType: NSPasteboard.PasteboardType(type)) }
        return item
    }
    if !restored.isEmpty { pb.writeObjects(restored) }
    print(digest(snapshot()))
default:
    exit(64)
}
SWIFT
}

finalize_perf_telemetry() {
    if [[ "$PERF_ANALYZED" == "1" ]]; then
        return 0
    fi
    PERF_ANALYZED=1
    if [[ -n "$PERF_MON_PID" ]]; then
        kill -TERM "$PERF_MON_PID" 2>/dev/null || true
        wait "$PERF_MON_PID" 2>/dev/null || true
        PERF_MON_PID=""
    fi
    if [[ ! -s "$RUN_DIR/perf_samples.csv" ]] || [[ ! -f "$SCRIPT_DIR/perf_analyzer.py" ]]; then
        return 0
    fi
    python3 - "$TMP_DIR/driver_result.json" "$TMP_DIR/perf_events.json" "$PERF_BASE_START" "$PERF_BASE_END" "$PERF_COOL_START" "$PERF_COOL_END" <<'PY' || true
import json
import sys
from pathlib import Path

drv_path = Path(sys.argv[1])
out_path = Path(sys.argv[2])
b_start, b_end, c_start, c_end = sys.argv[3:7]
events = []
if b_start and b_end:
    events.append({
        "name": "空闲基线 (3s)",
        "short_label": "Base",
        "category": "baseline",
        "start_epoch": float(b_start),
        "end_epoch": float(b_end),
    })
if drv_path.is_file():
    try:
        drv = json.loads(drv_path.read_text(encoding="utf-8"))
        for idx, st in enumerate(drv.get("steps") or [], start=1):
            if st.get("start_epoch") and st.get("end_epoch"):
                events.append({
                    "name": str(st.get("name") or f"Step {idx}"),
                    "short_label": f"#{idx}",
                    "category": str(st.get("perf_category") or "light"),
                    "start_epoch": float(st["start_epoch"]),
                    "end_epoch": float(st["end_epoch"]),
                })
    except (OSError, ValueError, TypeError):
        pass
if c_start and c_end:
    events.append({
        "name": "冷却回落 (5s)",
        "short_label": "Cool",
        "category": "cooldown",
        "start_epoch": float(c_start),
        "end_epoch": float(c_end),
    })
out_path.write_text(json.dumps(events, indent=2, ensure_ascii=False), encoding="utf-8")
PY
    python3 "$SCRIPT_DIR/perf_analyzer.py" \
        --csv "$RUN_DIR/perf_samples.csv" \
        --events "$TMP_DIR/perf_events.json" \
        --out-json "$RUN_DIR/perf_summary.json" \
        --out-svg "$RUN_DIR/perf_chart.svg" \
        --title "Oribar Live E2E — CPU & 物理内存时间序列（仅观测）" || true
}

emit_qa_report() {
    local status="$1"
    local err_summary="${2:-}"
    local blocked_reason="${3:-}"
    local write_stamp="${4:-0}"
    local extra_step_name="${5:-}"
    local extra_step_status="${6:-}"
    local extra_step_detail="${7:-}"

    # On a failure, say which system dialogs were on screen; the status stays FAIL. The driver records them at the
    # moment its step failed, other failure paths are checked here.
    local dialogs=""
    if [[ "$status" == "FAIL" ]]; then
        if [[ -f "$TMP_DIR/dialogs_at_failure.txt" ]]; then
            dialogs="$(cat "$TMP_DIR/dialogs_at_failure.txt")"
        elif [[ -x "$TMP_DIR/system_dialogs" ]]; then
            local dialog_rc=0
            dialogs="$("$TMP_DIR/system_dialogs" 2>&1)" || dialog_rc=$?
            [[ "$dialog_rc" -eq 0 ]] && dialogs="(未检测到系统弹窗)"
        else
            dialogs="(弹窗检测器未就绪)"
        fi
    fi

    finalize_perf_telemetry

    python3 - "$TMP_DIR/driver_result.json" "$TMP_DIR/report_payload.json" "$RUN_DIR" "$status" "$err_summary" "$blocked_reason" "$T_START" "$extra_step_name" "$extra_step_status" "$extra_step_detail" "$RUN_DIR/perf_summary.json" "$dialogs" <<'PY'
import json
import sys
import time
from pathlib import Path

drv_path = Path(sys.argv[1])
out_path = Path(sys.argv[2])
run_dir = sys.argv[3]
status = sys.argv[4]
err_summary = sys.argv[5]
blocked_reason = sys.argv[6]
t_start = float(sys.argv[7])
extra_name = sys.argv[8]
extra_status = sys.argv[9]
extra_detail = sys.argv[10]
perf_path = Path(sys.argv[11])
dialogs = sys.argv[12]

steps = []
shots = []
if drv_path.is_file():
    try:
        drv = json.loads(drv_path.read_text(encoding="utf-8"))
        steps = list(drv.get("steps") or [])
        shots = list(drv.get("screenshots") or [])
    except (OSError, json.JSONDecodeError):
        pass

if extra_name:
    steps.append({
        "name": extra_name,
        "status": extra_status or status,
        "elapsed_sec": 0.0,
        "detail": extra_detail,
        "screenshot": "",
    })

if dialogs:
    dialog_note = f"失败时刻屏幕上的系统弹窗: {dialogs}"
    err_summary = f"{err_summary}\n{dialog_note}"
    for step in steps:
        if step.get("status") == "FAIL":
            step["detail"] = f"{step.get('detail', '')}；{dialog_note}"

perf_summary = None
if perf_path.is_file():
    try:
        perf_summary = json.loads(perf_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        perf_summary = None

payload = {
    "project": "oribar",
    "kind": "live-e2e",
    "run_dir": run_dir,
    "status": status,
    "elapsed_sec": max(0.0, time.monotonic() - t_start),
    "total_cost_usd": 0.0,
    "steps": steps,
    "screenshots": shots,
    "cost_rows": [],
    "perf_summary": perf_summary,
    "notes": [
        "使用真机 /Applications/Oribar.app 进程，通过 AXUIElement + CGEvent 模拟真人键盘鼠标操作。",
        "执行前后校验 Oribar/config.json、~/Library/Preferences plist SHA-256，剪贴板历史 (id, updated_at, last_used_at) 摘要，以及系统剪贴板全部类型二进制摘要零污染。",
        "按键黑名单：绝不向 Clipboard / Launcher 发送 ⌘⌫、⇧⌘⌫、⌘1…9；⌘2 只在确认焦点窗口为 AI Chat 后发送；绝不点击 Reset Defaults / Save & Apply / Save。",
        "双击粘贴步骤 (BUG-O39) 只写入两条带随机 UUID 的标记行，结束后按文字定位、用其右键菜单 Delete 删除；系统剪贴板在步骤开始前须与基线一致，结束后在 Oribar 停止时恢复基线再重新启动 Oribar，避免被重新记录。",
        "性能遥测（100ms 原生内核采样）仅作为观测指标写入报告，与功能 E2E 门禁完全解耦。",
    ],
    "blocked_reasons": [blocked_reason] if blocked_reason else [],
    "manual_verify": [
        "首次 macOS 辅助功能 / 屏幕录制 / 钥匙串 Oribar Local Dev 签名授权弹窗需人工在 GUI 点允许。",
    ],
    "error_summary": err_summary,
}
out_path.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")
PY

    if [[ "$write_stamp" == "1" ]]; then
        python3 "$SCRIPT_DIR/qa_report.py" --emit-from-json "$TMP_DIR/report_payload.json" --write-stamp
    else
        python3 "$SCRIPT_DIR/qa_report.py" --emit-from-json "$TMP_DIR/report_payload.json"
    fi
}

cleanup() {
    if [[ -n "$PERF_MON_PID" ]] && kill -0 "$PERF_MON_PID" 2>/dev/null; then
        kill -TERM "$PERF_MON_PID" 2>/dev/null || true
        wait "$PERF_MON_PID" 2>/dev/null || true
    fi
    if [[ -n "$CAFFEINATE_PID" ]] && kill -0 "$CAFFEINATE_PID" 2>/dev/null; then
        kill "$CAFFEINATE_PID" 2>/dev/null || true
        wait "$CAFFEINATE_PID" 2>/dev/null || true
    fi
    if [[ -f "$TMP_DIR/pb_saved.plist" ]]; then
        # Restores only when the pasteboard actually changed (avoids a spurious clipboard capture).
        pasteboard_tool restore "$TMP_DIR/pb_saved.plist" >/dev/null 2>&1 || true
    fi
    rm -rf "$TMP_DIR"
}
trap cleanup EXIT

# Compiled up front so a failing step can name the on-screen system dialogs immediately.
swiftc -O "$SCRIPT_DIR/system_dialogs.swift" -o "$TMP_DIR/system_dialogs"

echo "==> Snapshot user config & preferences baseline..."
H_CONFIG_BEFORE="$(hash_or_missing "$CONFIG_FILE")"
H_ORIBAR_BEFORE="$(hash_or_missing "$PLIST_ORIBAR")"
H_CLIPROWS_BEFORE="$(clipboard_rows_digest)"
ls -1 "$HOME/Library/Preferences" | sort > "$TMP_DIR/prefs_before.txt"
H_PB_BEFORE="$(pasteboard_tool save "$TMP_DIR/pb_saved.plist")"
echo "    config(Oribar)=${H_CONFIG_BEFORE:0:12} clipboardRows=${H_CLIPROWS_BEFORE:0:12} pasteboard=${H_PB_BEFORE:0:12}"

echo "==> Preflight: checking Accessibility, Screen Recording, Lock state, and Oribar signature..."
PREFLIGHT_OUT="$(swift - <<'SWIFT'
import ApplicationServices
import CoreGraphics
import Foundation

let ax = AXIsProcessTrusted()
let sr = CGPreflightScreenCaptureAccess()
let sess = CGSessionCopyCurrentDictionary() as? [String: Any]
let lockedNum = sess?["CGSSessionScreenIsLocked"] as? NSNumber
let locked = lockedNum?.boolValue ?? false
print("AX=\(ax) SR=\(sr) LOCKED=\(locked)")
if !ax || !sr || locked {
    exit(2)
}
SWIFT
)" || {
    echo "BLOCKED: Live desktop preflight failed ($PREFLIGHT_OUT)." >&2
    emit_qa_report "BLOCKED" "Live desktop preflight failed ($PREFLIGHT_OUT)." "真机桌面前置检查未通过 ($PREFLIGHT_OUT)：请解锁 Mac 屏幕并确认已授予辅助功能与屏幕录制权限。" 0 "桌面前置权限与锁屏状态自检" "BLOCKED" "$PREFLIGHT_OUT"
    exit 2
}
echo "    Preflight OK: $PREFLIGHT_OUT"

if [[ ! -d "$APP_PATH" ]]; then
    echo "FAIL: $APP_PATH does not exist." >&2
    emit_qa_report "FAIL" "$APP_PATH does not exist." "" 0 "检查 /Applications/Oribar.app" "FAIL" "$APP_PATH 不存在"
    exit 1
fi
if ! codesign --verify --deep --strict "$APP_PATH"; then
    echo "FAIL: codesign verify failed for $APP_PATH." >&2
    emit_qa_report "FAIL" "codesign verify failed for $APP_PATH" "" 0 "校验 /Applications/Oribar.app 签名" "FAIL" "codesign --verify --strict 失败"
    exit 1
fi
CODESIGN_INFO="$(codesign -dvvv -r - "$APP_PATH" 2>&1)"
if [[ "${ALLOW_ADHOC:-0}" != "1" ]] && ! grep -q "Authority=Oribar Local Dev" <<< "$CODESIGN_INFO"; then
    echo "FAIL: $APP_PATH is not signed with 'Oribar Local Dev'." >&2
    echo "$CODESIGN_INFO" >&2
    emit_qa_report "FAIL" "$APP_PATH not signed with 'Oribar Local Dev'" "" 0 "校验 Oribar Local Dev 证书签名" "FAIL" "签名证书非 Oribar Local Dev"
    exit 1
fi

if ! pgrep -x Oribar >/dev/null 2>&1; then
    open "$APP_PATH"
    sleep 2
fi
ORIBAR_PID="$(pgrep -x Oribar | head -n 1)"
if [[ -z "$ORIBAR_PID" ]]; then
    echo "FAIL: Oribar process failed to start." >&2
    emit_qa_report "FAIL" "Oribar process failed to start." "" 0 "启动 Oribar.app" "FAIL" "未找到 Oribar 进程"
    exit 1
fi
echo "    Running Oribar PID=$ORIBAR_PID"

caffeinate -u -d &
CAFFEINATE_PID="$!"

echo "==> Starting 100ms syscall perf monitor & 3s idle baseline..."
if [[ -f "$SCRIPT_DIR/perf_monitor.swift" ]] && swiftc -O "$SCRIPT_DIR/perf_monitor.swift" -o "$TMP_DIR/perf_monitor" 2>/dev/null; then
    "$TMP_DIR/perf_monitor" "$ORIBAR_PID" "$RUN_DIR/perf_samples.csv" 100 >/dev/null 2>&1 &
    PERF_MON_PID="$!"
    PERF_BASE_START="$(python3 -c 'import time; print(f"{time.time():.3f}")')"
    sleep 3
    PERF_BASE_END="$(python3 -c 'import time; print(f"{time.time():.3f}")')"
fi

cat > "$TMP_DIR/driver.swift" <<'SWIFT'
import AppKit
import ApplicationServices
import CoreGraphics
import CryptoKit
import Foundation

let pid = Int32(CommandLine.arguments[1])!
let shotsDir = CommandLine.arguments[2]
let resultJsonPath = CommandLine.arguments[3]
let evSource = CGEventSource(stateID: .privateState)

struct StepRecord: Encodable {
    let name: String
    let status: String
    let elapsed_sec: Double
    let detail: String
    let screenshot: String
    let start_epoch: Double
    let end_epoch: Double
}

struct ShotRecord: Encodable {
    let file: String
    let caption: String
}

struct DriverResult: Encodable {
    let steps: [StepRecord]
    let screenshots: [ShotRecord]
}

var recordedSteps: [StepRecord] = []
var recordedShots: [ShotRecord] = []

func recordStep(_ name: String, status: String = "PASS", start: Date, detail: String, screenshot: String) {
    let now = Date()
    recordedSteps.append(StepRecord(
        name: name,
        status: status,
        elapsed_sec: max(0.0, now.timeIntervalSince(start)),
        detail: detail,
        screenshot: screenshot,
        start_epoch: start.timeIntervalSince1970,
        end_epoch: now.timeIntervalSince1970
    ))
}

func writeResultJSON() {
    let payload = DriverResult(steps: recordedSteps, screenshots: recordedShots)
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted]
    if let data = try? enc.encode(payload) {
        try? data.write(to: URL(fileURLWithPath: resultJsonPath))
    }
}

@discardableResult
func captureScreen(_ filename: String, caption: String) -> String {
    let outPath = (shotsDir as NSString).appendingPathComponent(filename)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-t", "png", outPath]
    do {
        try p.run()
        p.waitUntilExit()
    } catch {
        return ""
    }
    var captured = ""
    if p.terminationStatus == 0 && FileManager.default.fileExists(atPath: outPath) {
        recordedShots.append(ShotRecord(file: filename, caption: caption))
        captured = filename
    }
    // Checked after the capture, so a failing run keeps a screenshot of the off-screen state.
    if filename != "99_failure_state.png" {
        assertOribarWindowsOnScreen(filename)
    }
    return captured
}

func axVal(_ elem: AXUIElement, _ attr: String) -> CFTypeRef? {
    var out: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(elem, attr as CFString, &out)
    return err == .success ? out : nil
}

func collectAXTexts(_ elem: AXUIElement, out: inout [(String, CGRect)], depth: Int = 0) {
    if depth > 22 { return }
    var frame = CGRect.zero
    if let posRef = axVal(elem, kAXPositionAttribute),
       let sizeRef = axVal(elem, kAXSizeAttribute),
       CFGetTypeID(posRef) == AXValueGetTypeID(),
       CFGetTypeID(sizeRef) == AXValueGetTypeID() {
        var pt = CGPoint.zero
        var sz = CGSize.zero
        AXValueGetValue(posRef as! AXValue, .cgPoint, &pt)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &sz)
        frame = CGRect(origin: pt, size: sz)
    }
    for attr in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute] {
        if let s = axVal(elem, attr) as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            out.append((s, frame))
        }
    }
    if let children = axVal(elem, kAXChildrenAttribute) as? [AXUIElement] {
        for c in children {
            collectAXTexts(c, out: &out, depth: depth + 1)
        }
    }
}

func findAXElement(_ elem: AXUIElement, matching: (AXUIElement, String?, CGRect) -> Bool, depth: Int = 0) -> (AXUIElement, CGRect)? {
    if depth > 22 { return nil }
    var frame = CGRect.zero
    if let posRef = axVal(elem, kAXPositionAttribute),
       let sizeRef = axVal(elem, kAXSizeAttribute),
       CFGetTypeID(posRef) == AXValueGetTypeID(),
       CFGetTypeID(sizeRef) == AXValueGetTypeID() {
        var pt = CGPoint.zero
        var sz = CGSize.zero
        AXValueGetValue(posRef as! AXValue, .cgPoint, &pt)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &sz)
        frame = CGRect(origin: pt, size: sz)
    }
    let title = (axVal(elem, kAXTitleAttribute) as? String) ?? (axVal(elem, kAXDescriptionAttribute) as? String) ?? (axVal(elem, kAXValueAttribute) as? String)
    if matching(elem, title, frame) {
        return (elem, frame)
    }
    if let children = axVal(elem, kAXChildrenAttribute) as? [AXUIElement] {
        for c in children {
            if let hit = findAXElement(c, matching: matching, depth: depth + 1) {
                return hit
            }
        }
    }
    return nil
}

func onscreenWindows(forOwnerPID targetPID: Int32) -> [[String: Any]] {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
        return []
    }
    return list.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == targetPID }
}

var onScreenChecks = 0
var onScreenWindowsChecked = 0

/// Every Oribar window on screen right now must lie fully inside one screen's visible frame (BUG-O38: the menu-bar
/// menu had its top cut off above the screen while only its height was checked). Two windows the system draws under
/// our PID cover the menu bar by design and must lie inside the screen frame instead: the menu-bar status item (where
/// the OS lists it as ours) and the drag-image window, which AppKit sizes to the whole screen during any drag.
func assertOribarWindowsOnScreen(_ context: String) {
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
    func topLeft(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }
    let screens = NSScreen.screens.map { (frame: topLeft($0.frame), visible: topLeft($0.visibleFrame)) }
    onScreenChecks += 1
    for window in onscreenWindows(forOwnerPID: pid) {
        let layer = (window[kCGWindowLayer as String] as? Int) ?? 0
        guard let dict = window[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: dict) else {
            fail("On-screen check (\(context)): unreadable bounds for an Oribar window: \(window)")
        }
        onScreenWindowsChecked += 1
        let inside = screens.contains { screen in
            let isStatusItem = layer == 25 && bounds.height <= 44 && bounds.maxY <= screen.visible.minY
            let isSystemDragWindow = layer == Int(CGWindowLevelForKey(.draggingWindow))
            return (isStatusItem || isSystemDragWindow ? screen.frame : screen.visible).contains(bounds)
        }
        if !inside {
            fail("BUG-O38 on-screen check (\(context)): Oribar window layer=\(layer) frame=\(bounds) is not fully inside a visible frame \(screens.map(\.visible))")
        }
    }
}

func waitUntil(_ timeout: TimeInterval, pollInterval: TimeInterval = 0.03, _ cond: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if cond() { return true }
        Thread.sleep(forTimeInterval: pollInterval)
    }
    return cond()
}

func clickPoint(_ pt: CGPoint) {
    guard let move = CGEvent(mouseEventSource: evSource, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left),
          let down = CGEvent(mouseEventSource: evSource, mouseType: .leftMouseDown, mouseCursorPosition: pt, mouseButton: .left),
          let up = CGEvent(mouseEventSource: evSource, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left) else {
        return
    }
    move.flags = []
    down.flags = []
    up.flags = []
    move.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.04)
    down.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.03)
    up.post(tap: .cghidEventTap)
}

func sendKey(keyCode: CGKeyCode, flags: CGEventFlags = []) {
    guard let down = CGEvent(keyboardEventSource: evSource, virtualKey: keyCode, keyDown: true),
          let up = CGEvent(keyboardEventSource: evSource, virtualKey: keyCode, keyDown: false) else { return }
    down.flags = flags
    up.flags = []
    down.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.015)
    up.post(tap: .cghidEventTap)
}

func sendUnicode(_ text: String, delayUs: useconds_t) {
    for scalar in text.utf16 {
        var ch = scalar
        guard let down = CGEvent(keyboardEventSource: evSource, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: evSource, virtualKey: 0, keyDown: false) else { continue }
        down.flags = []
        up.flags = []
        down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &ch)
        up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &ch)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        usleep(delayUs)
    }
}

/// Real pointer drag: leftMouseDown at `from`, `steps` leftMouseDragged events along a straight line, then
/// leftMouseUp at `to` (unless `release` is false: the caller then checks state mid-drag and calls `releaseMouse`).
func dragPath(from: CGPoint, to: CGPoint, steps: Int = 12, stepDelay: TimeInterval = 0.016, release: Bool = true) {
    guard let move = CGEvent(mouseEventSource: evSource, mouseType: .mouseMoved, mouseCursorPosition: from, mouseButton: .left),
          let down = CGEvent(mouseEventSource: evSource, mouseType: .leftMouseDown, mouseCursorPosition: from, mouseButton: .left) else {
        return
    }
    move.flags = []
    down.flags = []
    move.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.04)
    down.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.06)
    let n = max(1, steps)
    for i in 1...n {
        let t = CGFloat(i) / CGFloat(n)
        let pt = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
        if let drag = CGEvent(mouseEventSource: evSource, mouseType: .leftMouseDragged, mouseCursorPosition: pt, mouseButton: .left) {
            drag.flags = []
            drag.post(tap: .cghidEventTap)
        }
        Thread.sleep(forTimeInterval: stepDelay)
    }
    if release {
        releaseMouse(at: to)
    }
}

func releaseMouse(at pt: CGPoint) {
    guard let up = CGEvent(mouseEventSource: evSource, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left) else { return }
    up.flags = []
    up.post(tap: .cghidEventTap)
}

/// Press and hold the left button at `pt` for `duration` seconds without moving, then release.
func pressHold(at pt: CGPoint, duration: TimeInterval) {
    guard let move = CGEvent(mouseEventSource: evSource, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left),
          let down = CGEvent(mouseEventSource: evSource, mouseType: .leftMouseDown, mouseCursorPosition: pt, mouseButton: .left) else {
        return
    }
    move.flags = []
    down.flags = []
    move.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: 0.04)
    down.post(tap: .cghidEventTap)
    Thread.sleep(forTimeInterval: max(0.0, duration))
    releaseMouse(at: pt)
}

func openURL(_ urlString: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = [urlString]
    try? p.run()
    p.waitUntilExit()
}

func assertFrontmostOribar() {
    _ = waitUntil(1.5) {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }
}

/// Writes the system dialogs on screen right now to `dialogs_at_failure.txt` in the run's temp directory.
func recordSystemDialogs() {
    let tmpDir = CommandLine.arguments[4] as NSString
    let p = Process()
    let pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: tmpDir.appendingPathComponent("system_dialogs"))
    p.standardOutput = pipe
    p.standardError = pipe
    var report = "(弹窗检测器执行失败)"
    if (try? p.run()) != nil {
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        p.waitUntilExit()
        report = p.terminationStatus == 0 ? "(未检测到系统弹窗)" : text
    }
    fputs("System dialogs on screen: \(report)\n", stderr)
    try? report.write(toFile: tmpDir.appendingPathComponent("dialogs_at_failure.txt"), atomically: true, encoding: .utf8)
}

/// Why a step could not be checked on this Mac right now; any entry makes the whole run BLOCKED, never PASS.
var blockedReasons: [String] = []

/// Undoes what a step wrote to the user's data (e.g. the paste step's marker rows) when that step fails midway.
var cleanupOnFail: (() -> Void)?

func fail(_ msg: String) -> Never {
    fputs("FAIL: \(msg)\n", stderr)
    let shot = captureScreen("99_failure_state.png", caption: "失败时刻桌面状态截图")
    if let cleanup = cleanupOnFail {
        cleanupOnFail = nil
        cleanup()
    }
    recordSystemDialogs()
    recordStep("失败异常点", status: "FAIL", start: Date(), detail: msg, screenshot: shot)
    writeResultJSON()
    exit(1)
}

let appAX = AXUIElementCreateApplication(pid)

// 1. Menu Bar StatusItem & Popover lifecycle
let s1Start = Date()
if let extras = axVal(appAX, kAXExtrasMenuBarAttribute) {
    let extrasElem = extras as! AXUIElement
    let findStatusItem: () -> (AXUIElement, CGRect)? = {
        findAXElement(extrasElem, matching: { elem, _, frame in
            let role = axVal(elem, kAXRoleAttribute) as? String
            return role == kAXMenuBarItemRole && frame.width > 4 && frame.height > 4
        })
    }
    // The first Accessibility call to Oribar makes macOS show its "<tool> Accessing Oribar" indicator in the menu
    // bar, which slides Oribar's status item sideways about 0.1 s later. A click at the frame read before the slide
    // lands on that indicator (the system's access panel opens, Oribar's popover does not). At the same moment macOS
    // replaces the status item with a new one and leaves the old copy on screen for another 0.70-0.79 s ("Releasing
    // kept-alive status item" in MenuBarAgent's log): a click in that time hits a dead picture of the icon and nothing
    // opens. Waiting 0.6 s put the click within 40 ms of that release: the 8 clicks before it (2026-12-22 and -25) opened
    // nothing, the 2 after it did. So click only once the icon has stayed put for 2 s, as a person looks at where the
    // icon is before clicking it.
    var settledStatusItem = findStatusItem()
    var statusItemStableSince = Date()
    let statusItemSettleDeadline = Date().addingTimeInterval(8)
    while Date().timeIntervalSince(statusItemStableSince) < 2 {
        guard Date() < statusItemSettleDeadline else {
            fail("Oribar's menu bar icon kept moving for 8 s; cannot click it reliably")
        }
        usleep(50_000)
        let next = findStatusItem()
        if next?.1 != settledStatusItem?.1 { statusItemStableSince = Date() }
        settledStatusItem = next
    }
    if let statusBtn = settledStatusItem {
        let center = CGPoint(x: statusBtn.1.midX, y: statusBtn.1.midY)
        let sysWide = AXUIElementCreateSystemWide()
        var hitElem: AXUIElement?
        var hitPid: pid_t = 0
        if AXUIElementCopyElementAtPosition(sysWide, Float(center.x), Float(center.y), &hitElem) == .success,
           let hitElem {
            AXUIElementGetPid(hitElem, &hitPid)
        }
        let isDirectlyClickable = (hitPid == pid)
        let triggerStatusItem: () -> Void = {
            if isDirectlyClickable {
                clickPoint(center)
            } else {
                _ = AXUIElementPerformAction(statusBtn.0, kAXPressAction as CFString)
            }
        }
        let outsideDismissPt = CGPoint(x: 8, y: 180)

        triggerStatusItem()
        guard waitUntil(1.5, { onscreenWindows(forOwnerPID: pid).contains(where: { ($0[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double ?? 0 > 120 }) }) else {
            // The step has failed whatever comes now; a second click only tells a lost click from a broken popover.
            let hitName = NSRunningApplication(processIdentifier: hitPid)?.localizedName ?? "pid \(hitPid)"
            triggerStatusItem()
            let second = waitUntil(1.5, { onscreenWindows(forOwnerPID: pid).contains(where: { ($0[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double ?? 0 > 120 }) })
            fail("Menu Bar popover did not appear on click (icon at \(statusBtn.1), under the pointer: \(hitName); a second click \(second ? "opened it, so the first one was lost" : "did not open it either"))")
        }
        Thread.sleep(forTimeInterval: 0.12)
        let sh1 = captureScreen("01_menubar_popover.png", caption: "菜单栏图标点击弹出 Popover")
        clickPoint(outsideDismissPt)
        guard waitUntil(0.45, { !onscreenWindows(forOwnerPID: pid).contains(where: { ($0[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double ?? 0 > 120 }) }) else {
            fail("Menu Bar popover did not dismiss on outside click #1")
        }
        Thread.sleep(forTimeInterval: 0.15)

        triggerStatusItem()
        guard waitUntil(1.5, { onscreenWindows(forOwnerPID: pid).contains(where: { ($0[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double ?? 0 > 120 }) }) else {
            fail("Menu Bar popover did not re-open #2")
        }
        Thread.sleep(forTimeInterval: 0.08)
        assertOribarWindowsOnScreen("menu re-open #2")
        sendKey(keyCode: 53) // Esc
        guard waitUntil(0.45, { !onscreenWindows(forOwnerPID: pid).contains(where: { ($0[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double ?? 0 > 120 }) }) else {
            fail("Menu Bar popover did not dismiss on Esc #2")
        }
        Thread.sleep(forTimeInterval: 0.15)

        triggerStatusItem()
        guard waitUntil(1.5, { onscreenWindows(forOwnerPID: pid).contains(where: { ($0[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double ?? 0 > 120 }) }) else {
            fail("Menu Bar popover did not re-open #3")
        }
        Thread.sleep(forTimeInterval: 0.08)
        assertOribarWindowsOnScreen("menu re-open #3")
        clickPoint(outsideDismissPt)
        guard waitUntil(0.45, { !onscreenWindows(forOwnerPID: pid).contains(where: { ($0[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double ?? 0 > 120 }) }) else {
            fail("Menu Bar popover did not dismiss on outside click #3")
        }
        Thread.sleep(forTimeInterval: 0.15)
        let modeNote = isDirectlyClickable ? "直接点击 StatusItem" : "StatusItem 处于系统菜单栏溢出区，通过 AXPress 触发"
        print("PASS: Menu Bar popover open / outside-click / Esc / reuse (\(modeNote))")
        recordStep("菜单栏 Popover 打开/外部点击/Esc/复用关闭", start: s1Start, detail: "完成 3 轮打开与关闭状态机校验（\(modeNote)）", screenshot: sh1)
    } else {
        print("WARN: Oribar NSStatusItem hidden in overflow; skipped menu bar icon click")
        recordStep("菜单栏 Popover 状态检查", start: s1Start, detail: "StatusItem 位于刘海/溢出区，已跳过图标点击", screenshot: "")
    }
} else {
    print("WARN: kAXExtrasMenuBarAttribute unavailable; skipped menu bar icon click")
    recordStep("菜单栏 Popover 状态检查", start: s1Start, detail: "kAXExtrasMenuBarAttribute 不可用，已跳过图标点击", screenshot: "")
}

// 2. Settings + Permissions non-empty + off-center Tab click + Snippets Manager closeable
let s2Start = Date()
openURL("oribar://settings")
guard waitUntil(2.0, {
    (axVal(appAX, kAXWindowsAttribute) as? [AXUIElement])?.contains(where: { w in
        ((axVal(w, kAXTitleAttribute) as? String) ?? "").contains("Settings")
    }) ?? false
}) else {
    fail("Settings window did not open")
}
assertFrontmostOribar()
Thread.sleep(forTimeInterval: 0.15)
if let wins = axVal(appAX, kAXWindowsAttribute) as? [AXUIElement],
   let settingsWin = wins.first(where: { ((axVal($0, kAXTitleAttribute) as? String) ?? "").contains("Settings") }) {
    var texts: [(String, CGRect)] = []
    collectAXTexts(settingsWin, out: &texts)
    let joined = texts.map(\.0).joined(separator: " | ")
    guard joined.contains("Accessibility") || joined.contains("辅助功能") else {
        fail("Settings General tab missing Permissions labels: \(joined)")
    }
    print("PASS: Settings Permissions rendered non-empty")
    let sh2 = captureScreen("02_settings_permissions.png", caption: "设置窗口与权限状态非空渲染")
    recordStep("打开设置并校验权限标签渲染", start: s2Start, detail: "权限页标签可见，非空白窗口", screenshot: sh2)

    // BUG-O40: the Launch at Login switch must match what macOS will do at login. Oribar records macOS's answer
    // (SMAppService status) in login-item.json at launch and on every flip; reading it needs no permission, unlike
    // `sfltool dumpbtm`, which asks for an administrator on some Macs. Read-only: the switch is not clicked (that
    // would rewrite config.json/plist and raise a "Login Items Added" banner mid-run).
    let s2LoginStart = Date()
    guard joined.contains("Launch at Login") || joined.contains("开机启动") else {
        fail("Settings General tab missing the Launch at Login row: \(joined)")
    }
    let supportDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/Oribar")
    guard let configData = try? Data(contentsOf: supportDir.appendingPathComponent("config.json")),
          let configJSON = try? JSONSerialization.jsonObject(with: configData) as? [String: Any],
          let wantsLaunchAtLogin = configJSON["launchAtLogin"] as? Bool else {
        fail("cannot read launchAtLogin from \(supportDir.path)/config.json")
    }
    let loginRecordURL = supportDir.appendingPathComponent("login-item.json")
    guard let recordData = try? Data(contentsOf: loginRecordURL),
          let record = try? JSONSerialization.jsonObject(with: recordData) as? [String: Any],
          let systemStatus = record["systemStatus"] as? String,
          let recordedPath = record["bundlePath"] as? String,
          let updatedAtText = record["updatedAt"] as? String,
          let updatedAt = ISO8601DateFormatter().date(from: updatedAtText) else {
        fail("BUG-O40: Oribar did not record its login-item status at launch (\(loginRecordURL.path) missing or unreadable)")
    }
    if let launched = NSRunningApplication(processIdentifier: pid)?.launchDate, updatedAt < launched.addingTimeInterval(-2) {
        fail("BUG-O40: login-item.json is older than this Oribar process (updated \(updatedAtText), launched \(launched))")
    }
    guard recordedPath == "/Applications/Oribar.app" else {
        fail("BUG-O40: login-item.json describes \(recordedPath), not /Applications/Oribar.app")
    }
    guard (systemStatus == "enabled") == wantsLaunchAtLogin else {
        fail("BUG-O40: Launch at Login is \(wantsLaunchAtLogin ? "ON" : "OFF") in config.json but macOS reports login item status '\(systemStatus)'")
    }
    print("PASS: Launch at Login \(wantsLaunchAtLogin ? "ON" : "OFF") matches macOS login item status '\(systemStatus)'")
    recordStep(
        "开机启动开关与系统登录项一致",
        start: s2LoginStart,
        detail: "config.json launchAtLogin=\(wantsLaunchAtLogin)，login-item.json systemStatus=\(systemStatus)（\(recordedPath)，\(updatedAtText)）",
        screenshot: sh2
    )

    // Off-center click Snippets tab
    let s2bStart = Date()
    if let snipTab = findAXElement(settingsWin, matching: { _, t, f in
        guard let t else { return false }
        return (t == "Snippets" || t == "文本片段") && f.width > 30 && f.height > 20
    }) {
        let pt = CGPoint(x: snipTab.1.minX + snipTab.1.width * 0.12, y: snipTab.1.midY)
        clickPoint(pt)
        Thread.sleep(forTimeInterval: 0.15)
        if let openBtn = findAXElement(settingsWin, matching: { _, t, f in
            guard let t else { return false }
            return (t == "Open Snippets Window" || t == "打开片段管理器") && f.width > 40
        }) {
            clickPoint(CGPoint(x: openBtn.1.minX + openBtn.1.width * 0.15, y: openBtn.1.midY))
            guard waitUntil(1.5, { onscreenWindows(forOwnerPID: pid).contains(where: { ($0[kCGWindowBounds as String] as? [String: Any])?["Width"] as? Double ?? 0 >= 770 }) }) else {
                fail("Snippets Manager window did not open from Settings tab")
            }
            assertFrontmostOribar()
            Thread.sleep(forTimeInterval: 0.15)
            let sh3 = captureScreen("03_snippets_manager.png", caption: "偏心点击打开文本片段管理器窗口")
            sendKey(keyCode: 53)
            Thread.sleep(forTimeInterval: 0.25)
            var snippetLeft = false
            for w in onscreenWindows(forOwnerPID: pid) {
                if let b = w[kCGWindowBounds as String] as? [String: Any],
                   let bw = b["Width"] as? Double, let bh = b["Height"] as? Double,
                   abs(bw - 780) < 4 && abs(bh - 520) < 4 {
                    snippetLeft = true
                }
            }
            if snippetLeft {
                fail("Snippets Manager failed to close on Esc!")
            }
            print("PASS: Snippets Manager opens via off-center Settings clicks and closes on Esc")
            recordStep("偏心点击打开片段管理器并 Esc 关闭", start: s2bStart, detail: "780x520 窗口打开与 Esc 关闭通过", screenshot: sh3)
        }
    }

    if let closeBtn = findAXElement(settingsWin, matching: { elem, _, f in
        (axVal(elem, kAXSubroleAttribute) as? String) == kAXCloseButtonSubrole && f.width > 4
    }) {
        clickPoint(CGPoint(x: closeBtn.1.midX, y: closeBtn.1.midY))
        Thread.sleep(forTimeInterval: 0.2)
    }
}

// 3. AI Chat no-key lockup check
let s3Start = Date()
openURL("oribar://ai")
guard waitUntil(2.0, {
    onscreenWindows(forOwnerPID: pid).contains(where: {
        let b = $0[kCGWindowBounds as String] as? [String: Any]
        return (b?["Width"] as? Double ?? 0) >= 675 && (b?["Height"] as? Double ?? 0) >= 515
    })
}) else {
    fail("AI Chat window did not open")
}
Thread.sleep(forTimeInterval: 0.18)
assertFrontmostOribar()
let sh4 = captureScreen("04_ai_chat_panel.png", caption: "AI 对话面板打开与无密钥不卡死状态验证")
if let aiWin = (axVal(appAX, kAXWindowsAttribute) as? [AXUIElement])?.first(where: { w in
    guard let szRef = axVal(w, kAXSizeAttribute) else { return false }
    var sz = CGSize.zero
    AXValueGetValue(szRef as! AXValue, .cgSize, &sz)
    return abs(sz.width - 680) < 6 && abs(sz.height - 520) < 6
}) {
    var aiTexts: [(String, CGRect)] = []
    collectAXTexts(aiWin, out: &aiTexts)
    let needsKey = aiTexts.contains(where: { $0.0.contains("Configure API Key") || $0.0.contains("配置 API 密钥") })
    if needsKey {
        if let composer = findAXElement(aiWin, matching: { elem, _, f in
            let role = axVal(elem, kAXRoleAttribute) as? String
            return (role == kAXTextFieldRole || role == kAXTextAreaRole) && f.width > 80 && f.height > 14
        }) {
            clickPoint(CGPoint(x: composer.1.midX, y: composer.1.midY))
            Thread.sleep(forTimeInterval: 0.08)
            sendUnicode("hello", delayUs: 10_000)
            Thread.sleep(forTimeInterval: 0.08)
            sendKey(keyCode: 36)
        } else if let configBtn = findAXElement(aiWin, matching: { _, t, f in
            guard let t else { return false }
            return (t.contains("Configure API Key") || t.contains("配置 API 密钥")) && f.width > 40
        }) {
            clickPoint(CGPoint(x: configBtn.1.midX, y: configBtn.1.midY))
        } else {
            fail("AI Chat has neither composer input nor Configure API Key button")
        }
        Thread.sleep(forTimeInterval: 0.25)
        var afterTexts: [(String, CGRect)] = []
        collectAXTexts(aiWin, out: &afterTexts)
        if !afterTexts.contains(where: { $0.0.contains("AI Provider Setup") || $0.0.contains("AI 服务配置") }) {
            fail("AI no-key modal overlay did not appear cleanly inside AI Chat window")
        }
        sendKey(keyCode: 53)
        Thread.sleep(forTimeInterval: 0.18)
        sendKey(keyCode: 53)
        Thread.sleep(forTimeInterval: 0.2)
        openURL("oribar://ai")
        guard waitUntil(1.5, {
            onscreenWindows(forOwnerPID: pid).contains(where: {
                let b = $0[kCGWindowBounds as String] as? [String: Any]
                return (b?["Width"] as? Double ?? 0) >= 675
            })
        }) else {
            fail("AI Chat locked up and failed to reopen after no-key send!")
        }
        Thread.sleep(forTimeInterval: 0.12)
        assertFrontmostOribar()
        assertOribarWindowsOnScreen("AI Chat re-open")
        sendKey(keyCode: 53)
        print("PASS: AI Chat no-key modal does not lock panel and reopens cleanly")
    } else {
        sendKey(keyCode: 53)
        print("PASS: AI Chat open/Esc check (API key already present)")
    }
    recordStep("AI 对话面板防卡死与重开校验", start: s3Start, detail: needsKey ? "无密钥拦截弹窗可 Esc 退回且重开不卡死" : "已有密钥，打开与 Esc 关闭通过", screenshot: sh4)
}

// 4. Launcher `bd` top visible row + rapid `128*6.5` input
let s4Start = Date()
openURL("oribar://search?q=bd")
guard waitUntil(2.0, {
    onscreenWindows(forOwnerPID: pid).contains(where: {
        let b = $0[kCGWindowBounds as String] as? [String: Any]
        return (b?["Width"] as? Double ?? 0) >= 740
    })
}) else {
    fail("Launcher did not open")
}
assertFrontmostOribar()
Thread.sleep(forTimeInterval: 0.35)
if let launcherWin = (axVal(appAX, kAXWindowsAttribute) as? [AXUIElement])?.first(where: { w in
    guard let szRef = axVal(w, kAXSizeAttribute) else { return false }
    var sz = CGSize.zero
    AXValueGetValue(szRef as! AXValue, .cgSize, &sz)
    return sz.width >= 740
}) {
    var texts: [(String, CGRect)] = []
    collectAXTexts(launcherWin, out: &texts)
    if let baidu = texts.first(where: { $0.0.lowercased().contains("baidu") }),
       let winPosRef = axVal(launcherWin, kAXPositionAttribute) {
        var winPt = CGPoint.zero
        AXValueGetValue(winPosRef as! AXValue, .cgPoint, &winPt)
        if baidu.1.minY > winPt.y + 180 {
            fail("Baidu is NOT in top visible rows (y=\(baidu.1.minY), winTop=\(winPt.y))")
        }
        print("PASS: Baidu appears near top of visible Launcher viewport")
    }
    sendKey(keyCode: 0, flags: .maskCommand) // Cmd+A select all
    usleep(30_000)
    sendKey(keyCode: 51) // Delete full query
    usleep(30_000)
    sendUnicode("128*6.5", delayUs: 3000)
    guard waitUntil(1.5, {
        var cur: [(String, CGRect)] = []
        collectAXTexts(launcherWin, out: &cur)
        return cur.contains(where: { $0.0.contains("832") })
    }) else {
        fail("Launcher showed stale result for rapid '128*6.5' (expected 832)")
    }
    print("PASS: Launcher Cmd+A cleared query and converged on 832 under 3ms/char rapid input")
    let sh5 = captureScreen("05_launcher_bd_and_calc.png", caption: "启动器 Cmd+A 全选删除后高速键入 128*6.5 收敛展示 832")
    sendKey(keyCode: 53)
    recordStep("启动器 Cmd+A 清空与搜索排名及高速输入稳定性", start: s4Start, detail: "bd 命中首屏靠前，Cmd+A 全选删除后键入 128*6.5 收敛结果为 832", screenshot: sh5)
}

// 4b-4d. Launcher pointer checks (BUG-O34 / BUG-O35 / BUG-O36). Zero pollution: no Return, no double click, no
// drop (a row drag is cancelled with Esc while the button is still held, on a temp file this driver created).
func launcherWindowBounds() -> CGRect? {
    for w in onscreenWindows(forOwnerPID: pid) {
        guard let b = w[kCGWindowBounds as String] as? [String: Any],
              let x = b["X"] as? Double, let y = b["Y"] as? Double,
              let bw = b["Width"] as? Double, let bh = b["Height"] as? Double,
              bw >= 740, bh >= 300 else { continue }
        return CGRect(x: x, y: y, width: bw, height: bh)
    }
    return nil
}

func launcherAXWindow() -> AXUIElement? {
    (axVal(appAX, kAXWindowsAttribute) as? [AXUIElement])?.first(where: { w in
        guard let f = axFrameOf(w) else { return false }
        return f.width >= 740
    })
}

func axTextsContain(_ win: AXUIElement, _ needles: [String]) -> Bool {
    var texts: [(String, CGRect)] = []
    collectAXTexts(win, out: &texts)
    return texts.contains(where: { t in needles.contains(where: { t.0.contains($0) }) })
}

let filterPopoverNeedles = ["Full-Text Search", "全文搜索"]

/// The Launcher filter button: AX description "Filter" / tooltip "Search Filters"; fallback = left-most small
/// button of the trailing header cluster (filter, usage medal, pin, settings).
func launcherFilterButtonCenter(_ win: AXUIElement, winFrame: CGRect) -> CGPoint? {
    if let hit = findAXElement(win, matching: { elem, t, f in
        guard (axVal(elem, kAXRoleAttribute) as? String) == kAXButtonRole, f.width > 4, f.height > 4,
              f.minY - winFrame.minY < 61 else { return false }
        let help = (axVal(elem, kAXHelpAttribute) as? String) ?? ""
        return t == "Filter" || help.hasPrefix("Search Filters") || help.hasPrefix("搜索筛选")
    }) {
        return CGPoint(x: hit.1.midX, y: hit.1.midY)
    }
    var frames: [(String, CGRect)] = []
    collectAXFrames(win, out: &frames)
    let cluster = frames.filter { $0.1.minY - winFrame.minY < 61 && $0.1.minX > winFrame.minX + 560 && $0.1.width <= 30 && $0.1.height <= 30 && $0.1.width >= 16 }
    guard let leftMost = cluster.min(by: { $0.1.minX < $1.1.minX }) else { return nil }
    return CGPoint(x: leftMost.1.midX, y: leftMost.1.midY)
}

/// A point inside the Launcher that hits no interactive control (so clicking it only tests popover dismissal).
func launcherNeutralPoint(_ winFrame: CGRect) -> CGPoint? {
    let unsafeRoles: Set<String> = [kAXButtonRole, kAXTextFieldRole, kAXTextAreaRole, kAXCheckBoxRole, kAXMenuButtonRole,
                                    kAXPopUpButtonRole, kAXRadioButtonRole, "AXLink", kAXCellRole, kAXRowRole,
                                    kAXIncrementorRole, kAXSliderRole, kAXComboBoxRole]
    let candidates = [
        CGPoint(x: winFrame.minX + 240, y: winFrame.minY + 470),
        CGPoint(x: winFrame.minX + 640, y: winFrame.minY + 300),
        CGPoint(x: winFrame.minX + 640, y: winFrame.minY + 440),
        CGPoint(x: winFrame.minX + 100, y: winFrame.minY + 400)
    ]
    let sysWide = AXUIElementCreateSystemWide()
    for pt in candidates {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(sysWide, Float(pt.x), Float(pt.y), &hit) == .success, let hit else { continue }
        var hitPid: pid_t = 0
        AXUIElementGetPid(hit, &hitPid)
        let role = (axVal(hit, kAXRoleAttribute) as? String) ?? ""
        if hitPid == pid && !unsafeRoles.contains(role) {
            return pt
        }
    }
    return nil
}

// 4a. IP lookup by keyboard (BUG-O44 / BUG-O45 / BUG-O46). It asks the real service, twice per run, because only that
// shows when the service turns Oribar away: BUG-O44 passed every test that had a fake network. Two well-known public
// addresses are looked up, never this Mac's own.
let s4aStart = Date()
let s4aName = "启动器查 IP 归属地：ip 地址 + Tab，再键入另一个地址"
enum IPAnswer {
    case found
    case unreachable(String)
    case missing([String])
}
/// Waits for the network number of the address, which only an answered lookup shows.
func waitForIPAnswer(_ networkNumber: String) -> IPAnswer {
    let notReached = ["Offline (", "Rate limit", "Lookup HTTP 429", "Lookup HTTP 5"]
    var texts: [(String, CGRect)] = []
    var note: String?
    let found = waitUntil(8.0, pollInterval: 0.1) {
        texts = []
        if let win = launcherAXWindow() { collectAXTexts(win, out: &texts) }
        note = texts.first(where: { t in notReached.contains(where: { t.0.contains($0) }) })?.0
        return note != nil || texts.contains(where: { $0.0.contains(networkNumber) })
    }
    if let note { return .unreachable(note) }
    return found ? .found : .missing(texts.map(\.0))
}
openURL("oribar://search?q=ip%208.8.8.8")
guard waitUntil(2.0, { launcherAXWindow().map { axTextsContain($0, ["IP Lookup: 8.8.8.8"]) } ?? false }) else {
    fail("G-IP: typing `ip 8.8.8.8` did not offer to look it up")
}
assertFrontmostOribar()
Thread.sleep(forTimeInterval: 0.3)
sendKey(keyCode: 48) // Tab
var s4aAnswer = waitForIPAnswer("AS15169")
if case .missing(let shown) = s4aAnswer {
    fail("BUG-O44 / BUG-O45: `ip 8.8.8.8` + Tab did not show where 8.8.8.8 is: \(shown)")
}
if case .found = s4aAnswer {
    sendUnicode("1.1.1.1", delayUs: 40_000)
    s4aAnswer = waitForIPAnswer("AS13335")
    if case .missing(let shown) = s4aAnswer {
        fail("BUG-O46: typing 1.1.1.1 after Tab did not look it up: \(shown)")
    }
}
if case .unreachable(let note) = s4aAnswer {
    let reason = "IP 归属地查询没能连上 ipwho.is（启动器显示：\(note)），无法验证。请确认网络正常后重跑。"
    print("BLOCKED: \(s4aName): \(reason)")
    blockedReasons.append(reason)
    recordStep(s4aName, status: "BLOCKED", start: s4aStart, detail: reason, screenshot: "")
} else {
    let sh5a = captureScreen("05a_launcher_ip_lookup.png", caption: "ip 8.8.8.8 按 Tab 查到归属地后，直接键入 1.1.1.1 查到另一个地址")
    sendKey(keyCode: 48, flags: .maskShift) // Shift+Tab
    guard waitUntil(1.0, { launcherAXWindow().map { !axTextsContain($0, ["IP Lookup:", "AS13335"]) } ?? false }) else {
        fail("G-IP: Shift+Tab did not leave the IP lookup")
    }
    print("PASS: IP lookup: Tab finds 8.8.8.8, typing 1.1.1.1 looks that up, Shift+Tab leaves")
    recordStep(s4aName, start: s4aStart, detail: "ip 8.8.8.8 + Tab 显示 AS15169；接着键入 1.1.1.1 显示 AS13335；Shift+Tab 退回普通搜索。真实请求 2 次，费用 US$0", screenshot: sh5a)
}
sendKey(keyCode: 53)
guard waitUntil(1.0, { launcherWindowBounds() == nil }) else {
    fail("Launcher did not close on Esc after the IP lookup")
}

// 4a2. Return on the kill row (BUG-O47). Exactly one Return, sent only while that row is the selected one: Return in the
// list it opens would really end a process.
let s4a2Start = Date()
openURL("oribar://search?q=kill")
// The buttons at the bottom belong to the selected row, so this one says that Return goes to the kill row.
guard waitUntil(3.0, { launcherAXWindow().map { axTextsContain($0, ["Browse Processes", "浏览进程"]) } ?? false }) else {
    fail("G-KILL: typing `kill` did not select its row")
}
assertFrontmostOribar()
Thread.sleep(forTimeInterval: 0.3)
sendKey(keyCode: 36) // Return, once
var s4a2Texts: [String] = []
func processRowsShown() -> [String] {
    var texts: [(String, CGRect)] = []
    if let win = launcherAXWindow() { collectAXTexts(win, out: &texts) }
    s4a2Texts = texts.map(\.0)
    return s4a2Texts.filter { $0.hasPrefix("PID ") }
}
guard waitUntil(5.0, pollInterval: 0.1, { Set(processRowsShown()).count > 5 }) else {
    fail("BUG-O47: Return on the kill row did not list the running processes: \(s4a2Texts)")
}
sendUnicode("launchd", delayUs: 40_000)
guard waitUntil(5.0, pollInterval: 0.1, { let rows = processRowsShown(); return !rows.isEmpty && rows.allSatisfy { $0.contains("launchd") } }) else {
    fail("BUG-O47: typing launchd did not filter the process list: \(s4a2Texts)")
}
let sh5a2 = captureScreen("05a2_launcher_kill_return.png", caption: "kill 按回车列出进程，接着键入 launchd 只剩匹配的进程（没有结束任何进程）")
sendKey(keyCode: 48, flags: .maskShift) // Shift+Tab
guard waitUntil(1.0, { processRowsShown().isEmpty }) else {
    fail("G-KILL: Shift+Tab did not leave the process list")
}
sendKey(keyCode: 53)
guard waitUntil(1.0, { launcherWindowBounds() == nil }) else {
    fail("Launcher did not close on Esc after the process list")
}
print("PASS: Return on the kill row lists the processes, typing filters them, nothing was ended")
recordStep("启动器 kill + 回车列出进程，再键入筛选", start: s4a2Start, detail: "只按一次回车，列出进程；键入 launchd 后只剩匹配的进程；没有结束任何进程", screenshot: sh5a2)

// 4b. BUG-O34: filter popover closes on an outside click and on Esc (Esc closes the popover first, not the Launcher)
let s4bStart = Date()
openURL("oribar://search?q=bd")
guard waitUntil(2.0, { launcherWindowBounds() != nil }), let lw4b = launcherAXWindow(), let lf4b = axFrameOf(lw4b) else {
    fail("Launcher did not re-open for the filter popover check")
}
assertFrontmostOribar()
Thread.sleep(forTimeInterval: 0.3)
guard let filterBtn = launcherFilterButtonCenter(lw4b, winFrame: lf4b) else {
    fail("G-POPOVER: Launcher filter button not found in the header AX tree")
}
clickPoint(filterBtn)
guard waitUntil(1.0, { axTextsContain(lw4b, filterPopoverNeedles) }) else {
    fail("G-POPOVER: clicking the Launcher filter button did not show 'Full-Text Search'")
}
let sh5b = captureScreen("05b_launcher_filter_popover.png", caption: "启动器筛选浮层由真实点击打开（Full-Text Search 可见）")
guard let neutral = launcherNeutralPoint(lf4b) else {
    fail("G-POPOVER: no neutral (non-control) point found inside the Launcher for the outside-click check")
}
clickPoint(neutral)
guard waitUntil(0.8, { !axTextsContain(lw4b, filterPopoverNeedles) }) else {
    fail("BUG-O34: Launcher filter popover stayed open after a click elsewhere in the Launcher")
}
guard launcherWindowBounds() != nil else {
    fail("BUG-O34: an outside click on the filter popover closed the whole Launcher")
}
clickPoint(filterBtn)
guard waitUntil(1.0, { axTextsContain(lw4b, filterPopoverNeedles) }) else {
    fail("G-POPOVER: Launcher filter popover did not re-open")
}
sendKey(keyCode: 53)
guard waitUntil(0.8, { !axTextsContain(lw4b, filterPopoverNeedles) }) else {
    fail("BUG-O34: Esc did not close the Launcher filter popover")
}
Thread.sleep(forTimeInterval: 0.15)
guard launcherWindowBounds() != nil else {
    fail("BUG-O34: Esc with the filter popover open closed the whole Launcher instead of only the popover")
}
print("PASS: Launcher filter popover: real click opens, outside click closes, Esc closes popover only")
recordStep("启动器筛选浮层：外部点击关闭 / Esc 先关浮层不关启动器", start: s4bStart, detail: "真实点击打开 Full-Text Search 浮层；点击启动器内空白处关闭；再次打开后 Esc 只关浮层，启动器仍在屏幕上", screenshot: sh5b)

// 4c. BUG-O35: the search header drags the Launcher (leading edge of the 61 pt search bar)
let s4cStart = Date()
guard let lb4c = launcherWindowBounds() else {
    fail("Launcher not on screen before the header drag check")
}
let headerGrab = CGPoint(x: lb4c.minX + 6, y: lb4c.minY + 30)
pressHold(at: headerGrab, duration: 0.45)
Thread.sleep(forTimeInterval: 0.15)
guard let lbHold = launcherWindowBounds() else {
    fail("G-HEADER: press-and-hold on the Launcher header closed the Launcher")
}
if abs(lbHold.minX - lb4c.minX) > 2 || abs(lbHold.minY - lb4c.minY) > 2 {
    fail("G-HEADER: press-and-hold without moving shifted the Launcher (\(lb4c.origin) -> \(lbHold.origin))")
}
dragPath(from: headerGrab, to: CGPoint(x: headerGrab.x + 120, y: headerGrab.y + 60), steps: 14, stepDelay: 0.016)
Thread.sleep(forTimeInterval: 0.25)
guard let lbMoved = launcherWindowBounds() else {
    fail("BUG-O35: Launcher disappeared while its header was dragged")
}
let movedDX = lbMoved.minX - lb4c.minX
let movedDY = lbMoved.minY - lb4c.minY
if max(abs(movedDX), abs(movedDY)) < 30 {
    fail("BUG-O35: dragging the Launcher search header moved the window only (\(movedDX), \(movedDY)) pt (expected >= 30 pt)")
}
let sh5c = captureScreen("05c_launcher_header_drag.png", caption: "拖动启动器搜索栏头部，窗口随指针移动")
let focusAfterDrag = focusedElementRoleAndValue().0
// Typing right after the drag must still land in the search query ("bd" -> "bdz"; nothing is executed).
sendUnicode("z", delayUs: 8_000)
guard waitUntil(1.0, { launcherAXWindow().map { axTextsContain($0, ["bdz"]) } ?? false }) else {
    sendKey(keyCode: 53)
    fail("BUG-O35: typing after the header drag did not land in the Launcher search field (focus role=\(focusAfterDrag))")
}
// Drag it back so the remembered session position stays where the user had it.
dragPath(from: CGPoint(x: lbMoved.minX + 6, y: lbMoved.minY + 30), to: headerGrab, steps: 14, stepDelay: 0.016)
Thread.sleep(forTimeInterval: 0.2)
sendKey(keyCode: 53)
guard waitUntil(1.0, { launcherWindowBounds() == nil }) else {
    fail("Launcher did not close on Esc after the header drag")
}
print("PASS: Launcher header drag moved the window by (\(Int(movedDX)), \(Int(movedDY))) pt; focus role after drag = \(focusAfterDrag)")
recordStep("启动器搜索栏头部拖动窗口", start: s4cStart, detail: "按住不动 0.45s 窗口不动不关闭；头部拖动后 kCGWindowBounds 位移 (\(Int(movedDX)), \(Int(movedDY))) pt ≥ 30pt；拖动后键入 z 落入搜索框（bd→bdz）；拖回原位后 Esc 关闭", screenshot: sh5c)
Thread.sleep(forTimeInterval: 0.2)

// 4c2. BUG-O41 / BUG-O42: a real header drag through the screen center draws no full-screen guide line and does not
// snap, and the window follows the pointer within a few ms (the WindowServer moves it) instead of landing a display
// frame behind it. Latency = time from posting each leftMouseDragged to the window's kCGWindowBounds changing.
func launcherWindowIDAndBounds() -> (CGWindowID, CGRect)? {
    for w in onscreenWindows(forOwnerPID: pid) {
        guard let dict = w[kCGWindowBounds as String] as? NSDictionary,
              let b = CGRect(dictionaryRepresentation: dict), b.width >= 740, b.height >= 300,
              let num = w[kCGWindowNumber as String] as? NSNumber else { continue }
        return (CGWindowID(num.uint32Value), b)
    }
    return nil
}
func windowBounds(_ id: CGWindowID) -> CGRect? {
    var ids: [UnsafeRawPointer?] = [UnsafeRawPointer(bitPattern: UInt(id))]
    guard let arr = CFArrayCreate(nil, &ids, 1, nil),
          let desc = CGWindowListCreateDescriptionFromArray(arr) as? [[String: Any]],
          let dict = desc.first?[kCGWindowBounds as String] as? NSDictionary else { return nil }
    return CGRect(dictionaryRepresentation: dict)
}
func postMouse(_ type: CGEventType, _ pt: CGPoint) {
    guard let e = CGEvent(mouseEventSource: evSource, mouseType: type, mouseCursorPosition: pt, mouseButton: .left) else { return }
    e.flags = []
    e.post(tap: .cghidEventTap)
}
/// A WindowServer window drag (performDrag) ignores the first ~9 pt of pointer travel and then catches up in full
/// (measured: a 8 pt drag moves nothing, a 10 pt drag moves 10 pt). To land a window on an exact spot that may be
/// only a few points away, leave the start by 80 pt first and then go to the target, all in one press.
func dragViaDetour(from: CGPoint, to: CGPoint, release: Bool = true) {
    let via = CGPoint(x: from.x, y: from.y + 80)
    dragPath(from: from, to: via, steps: 10, stepDelay: 0.016, release: false)
    for k in 1...12 {
        let t = CGFloat(k) / 12
        postMouse(.leftMouseDragged, CGPoint(x: via.x + (to.x - via.x) * t, y: via.y + (to.y - via.y) * t))
        Thread.sleep(forTimeInterval: 0.016)
    }
    if release { releaseMouse(at: to) }
}
let s4c2Start = Date()
openURL("oribar://search?q=bd")
guard waitUntil(2.0, { launcherWindowBounds() != nil }), let lwPair = launcherWindowIDAndBounds() else {
    fail("Launcher did not re-open for the drag guide / latency check")
}
let (lwID, lbHome) = lwPair
assertFrontmostOribar()
Thread.sleep(forTimeInterval: 0.3)
let primaryH4c2 = NSScreen.screens.first?.frame.height ?? 0
let screens4c2 = NSScreen.screens.map { s -> (frame: CGRect, visible: CGRect) in
    let f = s.frame, v = s.visibleFrame
    return (CGRect(x: f.minX, y: primaryH4c2 - f.maxY, width: f.width, height: f.height),
            CGRect(x: v.minX, y: primaryH4c2 - v.maxY, width: v.width, height: v.height))
}
guard let scr4c2 = screens4c2.first(where: { $0.frame.contains(CGPoint(x: lbHome.midX, y: lbHome.midY)) }) else {
    sendKey(keyCode: 53)
    fail("Launcher center \(lbHome) is on no screen")
}
func fullScreenOverlays() -> [String] {
    let dragLevel = Int(CGWindowLevelForKey(.draggingWindow))
    return onscreenWindows(forOwnerPID: pid).compactMap { w in
        let layer = (w[kCGWindowLayer as String] as? Int) ?? 0
        guard layer != dragLevel, let dict = w[kCGWindowBounds as String] as? NSDictionary,
              let b = CGRect(dictionaryRepresentation: dict),
              b.width >= scr4c2.frame.width - 1, b.height >= scr4c2.frame.height - 1 else { return nil }
        return "layer \(layer) \(Int(b.width))x\(Int(b.height))"
    }
}
let homeGrab = CGPoint(x: lbHome.minX + 6, y: lbHome.minY + 30)
// Window center ends 3 pt right of and below the visible frame's center: inside the old 8 pt snap radius on both axes.
let toCenter = CGPoint(x: scr4c2.visible.midX + 3 - lbHome.midX, y: scr4c2.visible.midY + 3 - lbHome.midY)
let centerGrab = CGPoint(x: homeGrab.x + toCenter.x, y: homeGrab.y + toCenter.y)
var pointerNow = centerGrab
var buttonHeld = true
cleanupOnFail = {
    if buttonHeld { releaseMouse(at: pointerNow) }
    Thread.sleep(forTimeInterval: 0.2)
    if let b = launcherWindowBounds() {
        dragViaDetour(from: CGPoint(x: b.minX + 6, y: b.minY + 30), to: homeGrab)
        Thread.sleep(forTimeInterval: 0.2)
    }
    sendKey(keyCode: 53)
}
dragViaDetour(from: homeGrab, to: centerGrab, release: false)
Thread.sleep(forTimeInterval: 0.3)
let overlaysMidDrag = fullScreenOverlays()
if !overlaysMidDrag.isEmpty {
    fail("BUG-O41: dragging the Launcher header near the screen center put full-screen guide line window(s) on screen: \(overlaysMidDrag)")
}
let sh5c2 = captureScreen("05c2_launcher_header_drag_center.png", caption: "按住启动器头部拖到屏幕正中附近（按键未松开）：屏幕上没有参考线")
releaseMouse(at: centerGrab)
buttonHeld = false
Thread.sleep(forTimeInterval: 0.3)
guard let lbCenter = launcherWindowBounds() else {
    fail("BUG-O41: the Launcher disappeared after the header drag to the screen center")
}
let snapOff = CGPoint(x: lbCenter.minX - (lbHome.minX + toCenter.x), y: lbCenter.minY - (lbHome.minY + toCenter.y))
if abs(snapOff.x) > 1.5 || abs(snapOff.y) > 1.5 {
    fail("BUG-O41: the Launcher snapped toward the screen center instead of staying under the pointer (off by \(snapOff.x), \(snapOff.y) pt)")
}
let overlaysAfter = fullScreenOverlays()
if !overlaysAfter.isEmpty {
    fail("BUG-O41: a full-screen guide line window is still on screen after the drag was released: \(overlaysAfter)")
}
// Figure-eight of 240 drag events at 120 Hz (radius 140 x 90 pt) around the center position.
let latGrab = CGPoint(x: lbCenter.minX + 6, y: lbCenter.minY + 30)
postMouse(.mouseMoved, latGrab)
Thread.sleep(forTimeInterval: 0.08)
postMouse(.leftMouseDown, latGrab)
buttonHeld = true
pointerNow = latGrab
Thread.sleep(forTimeInterval: 0.12)
let latSteps = 240
var latencies: [Double] = []
var lastOrigin = lbCenter.origin
var overlaysDuringLoop: [String] = []
for i in 0..<latSteps {
    let a = Double(i) / 120.0 * 2 * .pi
    pointerNow = CGPoint(x: latGrab.x + 140 * sin(a), y: latGrab.y + 90 * sin(2 * a))
    let sent = DispatchTime.now().uptimeNanoseconds
    postMouse(.leftMouseDragged, pointerNow)
    while DispatchTime.now().uptimeNanoseconds - sent < 30_000_000 {
        if let b = windowBounds(lwID), b.origin != lastOrigin {
            lastOrigin = b.origin
            latencies.append(Double(DispatchTime.now().uptimeNanoseconds - sent) / 1e6)
            break
        }
        usleep(250)
    }
    if i % 60 == 30, overlaysDuringLoop.isEmpty { overlaysDuringLoop = fullScreenOverlays() }
    let spent = DispatchTime.now().uptimeNanoseconds - sent
    if spent < 8_333_000 { usleep(useconds_t((8_333_000 - spent) / 1000)) }
}
releaseMouse(at: pointerNow)
buttonHeld = false
Thread.sleep(forTimeInterval: 0.3)
let latSorted = latencies.sorted()
func latPct(_ p: Double) -> Double {
    latSorted.isEmpty ? .infinity : latSorted[min(latSorted.count - 1, Int(Double(latSorted.count) * p))]
}
let latP50 = latPct(0.5), latP90 = latPct(0.9)
let latSummary = String(format: "median %.1f ms, p90 %.1f ms, max %.1f ms, window moved on %d/%d drag events",
                        latP50, latP90, latSorted.last ?? .infinity, latencies.count, latSteps)
print("INFO: Launcher header drag latency (real 120 Hz figure-eight): \(latSummary)")
if !overlaysDuringLoop.isEmpty {
    fail("BUG-O41: a full-screen guide line window appeared while the Launcher was dragged around the screen center: \(overlaysDuringLoop)")
}
if latP50 > 8 || latP90 > 14 || Double(latencies.count) < Double(latSteps) * 0.9 {
    fail("BUG-O42: the Launcher trails the pointer during a real header drag: \(latSummary) (limit: median <= 8 ms, p90 <= 14 ms, moved on >= 90% of events)")
}
// Put it back where it opened so the remembered session position stays where the user had it.
guard let lbEnd = launcherWindowBounds() else {
    fail("BUG-O42: the Launcher disappeared during the fast header drag")
}
dragViaDetour(from: CGPoint(x: lbEnd.minX + 6, y: lbEnd.minY + 30), to: homeGrab)
Thread.sleep(forTimeInterval: 0.25)
let lbBack = launcherWindowBounds()
cleanupOnFail = nil
sendKey(keyCode: 53)
guard waitUntil(1.0, { launcherWindowBounds() == nil }) else {
    fail("Launcher did not close on Esc after the drag latency check")
}
if let lbBack, abs(lbBack.minX - lbHome.minX) > 1.5 || abs(lbBack.minY - lbHome.minY) > 1.5 {
    fail("Launcher header drag back to where it opened ended at \(lbBack.origin), not \(lbHome.origin)")
}
print("PASS: Launcher header drag through the screen center: no guide line, no snap; \(latSummary)")
recordStep("启动器头部拖动：无参考线、无吸附、窗口紧跟指针", start: s4c2Start, detail: "真实拖动让窗口中心停在屏幕中心偏 (3,3)pt 处：按住期间和松开后都没有本进程的全屏窗口（参考线），松开后窗口位置 = 指针位移（误差 ≤1.5pt，无吸附）；120Hz 8 字形 \(latSteps) 次拖动事件，事件到 kCGWindowBounds 变化：\(latSummary)（门限 中位 ≤8ms、p90 ≤14ms、≥90% 事件移动）；拖回原位后 Esc 关闭", screenshot: sh5c2)
Thread.sleep(forTimeInterval: 0.2)

// 4c3. Hiding the Launcher (Esc) while its header drag is still held: the WindowServer owns that move, and the
// Launcher must stay hidden through the rest of the drag and after the release (no ghost window).
let s4c3Start = Date()
openURL("oribar://search?q=bd")
guard waitUntil(2.0, { launcherWindowBounds() != nil }), let lbHide = launcherWindowBounds() else {
    fail("Launcher did not re-open for the hide-during-drag check")
}
assertFrontmostOribar()
Thread.sleep(forTimeInterval: 0.3)
let hideGrab = CGPoint(x: lbHide.minX + 6, y: lbHide.minY + 30)
var hidePointer = CGPoint(x: hideGrab.x + 60, y: hideGrab.y + 30)
cleanupOnFail = { releaseMouse(at: hidePointer); Thread.sleep(forTimeInterval: 0.2); sendKey(keyCode: 53) }
dragPath(from: hideGrab, to: hidePointer, steps: 8, stepDelay: 0.016, release: false)
Thread.sleep(forTimeInterval: 0.15)
sendKey(keyCode: 53)
guard waitUntil(1.0, { launcherWindowBounds() == nil }) else {
    fail("Esc did not hide the Launcher while its header drag was held")
}
for k in 1...8 {
    hidePointer = CGPoint(x: hideGrab.x + 60 + CGFloat(k) * 10, y: hideGrab.y + 30 + CGFloat(k) * 5)
    postMouse(.leftMouseDragged, hidePointer)
    Thread.sleep(forTimeInterval: 0.016)
}
let visibleWhileHeld = launcherWindowBounds() != nil
releaseMouse(at: hidePointer)
Thread.sleep(forTimeInterval: 0.6)
let visibleAfterRelease = launcherWindowBounds()
let sh5c3 = captureScreen("05c3_launcher_hidden_mid_drag.png", caption: "头部拖动按住时按 Esc 隐藏启动器，继续拖动并松开后启动器不再出现")
cleanupOnFail = nil
if visibleWhileHeld || visibleAfterRelease != nil {
    if visibleAfterRelease != nil { sendKey(keyCode: 53) }
    fail("Launcher came back on screen after it was hidden mid header drag (while held: \(visibleWhileHeld), after release: \(visibleAfterRelease.map { "\($0)" } ?? "no"))")
}
print("PASS: Launcher hidden mid header drag stays hidden through the rest of the drag and after the release")
recordStep("启动器头部拖动途中隐藏：松开后不复现", start: s4c3Start, detail: "按住头部拖动 60pt 后按 Esc，启动器隐藏；继续拖 8 次并松开，按住期间与松开 0.6s 后 kCGWindowList 都没有启动器窗口", screenshot: sh5c3)
Thread.sleep(forTimeInterval: 0.2)

// 4d. BUG-O36: dragging a file row keeps the Launcher visible mid-drag; Esc cancels the drag (no drop anywhere)
let s4dStart = Date()
let dragProbeDir = (CommandLine.arguments.count > 4 ? CommandLine.arguments[4] : NSTemporaryDirectory()) + "/oribar_e2e_drag_probe_dir"
let dragProbeName = "oribar_e2e_drag_probe.txt"
try? FileManager.default.createDirectory(atPath: dragProbeDir, withIntermediateDirectories: true)
FileManager.default.createFile(atPath: dragProbeDir + "/" + dragProbeName, contents: Data("oribar live e2e drag probe\n".utf8))
var navQuery = URLComponents()
navQuery.scheme = "oribar"
navQuery.host = "search"
navQuery.queryItems = [URLQueryItem(name: "q", value: (dragProbeDir as NSString).resolvingSymlinksInPath + "/")]
openURL(navQuery.string ?? "oribar://search")
guard waitUntil(2.0, { launcherWindowBounds() != nil }), let lw4d = launcherAXWindow() else {
    fail("Launcher did not open on the drag-probe directory")
}
assertFrontmostOribar()
var probeRow: (String, CGRect)?
_ = waitUntil(2.0, {
    var texts: [(String, CGRect)] = []
    collectAXTexts(lw4d, out: &texts)
    // Results list only (left 480 pt): the preview pane on the right repeats the file name.
    let listMaxX = (launcherWindowBounds()?.minX ?? 0) + 480
    probeRow = texts.first(where: { $0.0.contains(dragProbeName) && $0.1.width > 4 && $0.1.height > 4 && $0.1.minX < listMaxX })
    return probeRow != nil
})
guard let probeRow, let lb4d = launcherWindowBounds() else {
    sendKey(keyCode: 53)
    fail("G-DRAG: file-backed probe row '\(dragProbeName)' not listed in the Launcher (path navigation)")
}
// Grab the row on its title text, inside the 480 pt results list.
let rowGrab = CGPoint(x: min(probeRow.1.midX, lb4d.minX + 300), y: probeRow.1.midY)
dragPath(from: rowGrab, to: CGPoint(x: rowGrab.x + 10, y: rowGrab.y + 70), steps: 12, stepDelay: 0.02, release: false)
Thread.sleep(forTimeInterval: 0.35)
let visibleMidDrag = launcherWindowBounds() != nil
let sh5d = captureScreen("05d_launcher_row_drag_mid.png", caption: "拖动文件结果行途中（按键未松开）启动器仍在屏幕上")
sendKey(keyCode: 53) // Esc while the button is held: cancels the drag session, nothing is dropped
Thread.sleep(forTimeInterval: 0.2)
releaseMouse(at: CGPoint(x: rowGrab.x + 10, y: rowGrab.y + 70))
Thread.sleep(forTimeInterval: 0.5)
// (~/Desktop is TCC-protected and is deliberately not read: a permission prompt would block the run. The drag is
// cancelled with Esc before release, so nothing is dropped; a move of the probe file would still be caught here.)
if !FileManager.default.fileExists(atPath: dragProbeDir + "/" + dragProbeName) {
    fail("G-LEAK: the cancelled row drag moved the probe file '\(dragProbeName)' out of its temp directory")
}
if !visibleMidDrag {
    fail("BUG-O36: the Launcher was hidden mid-drag while a file row was being dragged")
}
if launcherWindowBounds() != nil {
    sendKey(keyCode: 53)
}
guard waitUntil(1.0, { launcherWindowBounds() == nil }) else {
    fail("Launcher did not close on Esc after the cancelled row drag")
}
guard waitUntil(0.8, {
    onscreenWindows(forOwnerPID: pid).allSatisfy { w in
        let layer = (w[kCGWindowLayer as String] as? Int) ?? 0
        let h = ((w[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double) ?? 0
        return layer == 25 && h <= 44
    }
}) else {
    fail("G-LEAK: ghost Oribar windows left after the row drag: \(onscreenWindows(forOwnerPID: pid))")
}
try? FileManager.default.removeItem(atPath: dragProbeDir)
print("PASS: Launcher stayed visible during a file-row drag; Esc cancelled the drag and closed the Launcher with zero ghost windows")
recordStep("启动器文件行拖动：拖动途中启动器保持可见 / Esc 关闭零残留", start: s4dStart, detail: "临时探针文件行向下拖动 70pt（按键未松开）时启动器仍在屏幕上；Esc 取消拖动（无任何投放）后松开，再 Esc 关闭启动器，零幽灵窗口，探针文件仍在原临时目录（未被移动）", screenshot: sh5d)
Thread.sleep(forTimeInterval: 0.2)

// ---- Audit 2026-12-15 safe live checks (Translate / Notes / AI Chat) ----
// Safety rules: never send ⌘⌫ / ⇧⌘⌫ / ⌘1…9 unless the focused Oribar window is verified to be AI Chat;
// never press Return in Translate (would hit a paid translation API); never type into Notes (real notes);
// never press Reset Defaults / Save & Apply / Save.

func axFrameOf(_ elem: AXUIElement) -> CGRect? {
    guard let posRef = axVal(elem, kAXPositionAttribute),
          let sizeRef = axVal(elem, kAXSizeAttribute),
          CFGetTypeID(posRef) == AXValueGetTypeID(),
          CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
    var pt = CGPoint.zero
    var sz = CGSize.zero
    AXValueGetValue(posRef as! AXValue, .cgPoint, &pt)
    AXValueGetValue(sizeRef as! AXValue, .cgSize, &sz)
    return CGRect(origin: pt, size: sz)
}

func oribarWindow(width: CGFloat, height: CGFloat? = nil) -> AXUIElement? {
    (axVal(appAX, kAXWindowsAttribute) as? [AXUIElement])?.first(where: { w in
        guard let f = axFrameOf(w) else { return false }
        return abs(f.width - width) < 6 && (height == nil || abs(f.height - height!) < 6)
    })
}

func focusedOribarWindowFrame() -> CGRect? {
    guard let ref = axVal(appAX, kAXFocusedWindowAttribute) else { return nil }
    return axFrameOf(ref as! AXUIElement)
}

func focusedElementRoleAndValue() -> (String, String) {
    guard let ref = axVal(appAX, kAXFocusedUIElementAttribute) else { return ("", "") }
    let el = ref as! AXUIElement
    return ((axVal(el, kAXRoleAttribute) as? String) ?? "", (axVal(el, kAXValueAttribute) as? String) ?? "")
}

func collectAXFrames(_ elem: AXUIElement, out: inout [(String, CGRect)], depth: Int = 0) {
    if depth > 22 { return }
    if let f = axFrameOf(elem), f.width > 0, f.height > 0 {
        let label = (axVal(elem, kAXTitleAttribute) as? String) ?? (axVal(elem, kAXDescriptionAttribute) as? String) ?? ((axVal(elem, kAXRoleAttribute) as? String) ?? "?")
        out.append((label, f))
    }
    if let children = axVal(elem, kAXChildrenAttribute) as? [AXUIElement] {
        for c in children { collectAXFrames(c, out: &out, depth: depth + 1) }
    }
}

func findButton(in root: AXUIElement, titles: [String]) -> AXUIElement? {
    findAXElement(root, matching: { elem, t, f in
        guard let t, f.width > 2 else { return false }
        return (axVal(elem, kAXRoleAttribute) as? String) == kAXButtonRole && titles.contains(t)
    })?.0
}

func selectedRoleTitle(in win: AXUIElement, sidebarMaxX: CGFloat) -> String? {
    findAXElement(win, matching: { elem, _, f in
        guard f.maxX <= sidebarMaxX, (axVal(elem, kAXRoleAttribute) as? String) == kAXButtonRole else { return false }
        return (axVal(elem, kAXSelectedAttribute) as? Bool) == true
    }).flatMap { hit in
        let desc = (axVal(hit.0, kAXDescriptionAttribute) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (axVal(hit.0, kAXTitleAttribute) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let desc, !desc.isEmpty { return desc }
        if let title, !title.isEmpty { return title }
        return "selected"
    }
}

/// Guarded key sender: refuses dangerous chords unless the focused Oribar window is the expected one.
func sendGuardedKey(keyCode: CGKeyCode, flags: CGEventFlags, requireWindowSize: CGSize) {
    guard let f = focusedOribarWindowFrame(),
          abs(f.width - requireWindowSize.width) < 6,
          abs(f.height - requireWindowSize.height) < 6 else {
        fail("Safety guard: refused to send key \(keyCode) flags=\(flags.rawValue); focused window is not \(requireWindowSize)")
    }
    sendKey(keyCode: keyCode, flags: flags)
}

let menuBarHeightAX: CGFloat = {
    guard let main = NSScreen.screens.first else { return 24 }
    return main.frame.maxY - main.visibleFrame.maxY
}()

// 6. Translate: G-FRAME (top gap ≥ 8pt, all AX children inside frame) + G-FOCUS + typing + Cmd+A/Backspace + Esc
let s6Start = Date()
openURL("oribar://translate")
guard waitUntil(2.0, { oribarWindow(width: 560) != nil }) else {
    fail("Translate window did not open")
}
assertFrontmostOribar()
Thread.sleep(forTimeInterval: 0.35)
guard let trWin = oribarWindow(width: 560), let trFrame = axFrameOf(trWin) else {
    fail("Translate window lost before inspection")
}
let topGap = trFrame.minY - menuBarHeightAX
if topGap < 8 {
    fail("G-FRAME: Translate top gap below menu bar is \(topGap)pt (< 8pt)")
}
var trFrames: [(String, CGRect)] = []
collectAXFrames(trWin, out: &trFrames)
let trBounds = trFrame.insetBy(dx: -1, dy: -1)
let trOverflow = trFrames.filter { !trBounds.contains($0.1) }
if !trOverflow.isEmpty {
    fail("G-FRAME: Translate AX children outside window \(trFrame): \(trOverflow.prefix(5))")
}
let (trRole, _) = focusedElementRoleAndValue()
guard trRole == kAXTextAreaRole || trRole == kAXTextFieldRole else {
    fail("G-FOCUS: Translate opened without a focused text input (focused role=\(trRole))")
}
let shTr = captureScreen("07_translate_frame_focus.png", caption: "Translate 顶部间距 ≥8pt、子元素不越界、输入框自动聚焦")
sendUnicode("Oribar E2E", delayUs: 8_000)
guard waitUntil(1.0, { focusedElementRoleAndValue().1.contains("Oribar E2E") }) else {
    fail("Typing did not land in Translate input (value=\(focusedElementRoleAndValue().1))")
}
sendGuardedKey(keyCode: 0, flags: .maskCommand, requireWindowSize: trFrame.size) // Cmd+A
usleep(40_000)
sendGuardedKey(keyCode: 51, flags: [], requireWindowSize: trFrame.size) // Backspace (no modifiers)
guard waitUntil(1.0, { focusedElementRoleAndValue().1.isEmpty }) else {
    fail("Cmd+A + Backspace did not clear Translate input (value=\(focusedElementRoleAndValue().1))")
}
sendKey(keyCode: 53)
guard waitUntil(1.0, { oribarWindow(width: 560) == nil }) else {
    fail("Translate did not close on Esc")
}
print("PASS: Translate G-FRAME gap=\(Int(topGap))pt, \(trFrames.count) AX frames inside, G-FOCUS, typing, Cmd+A+Backspace, Esc")
recordStep("Translate 顶部间距/越界/自动聚焦/输入/全选删除/Esc", start: s6Start, detail: "顶部间距 \(Int(topGap))pt，\(trFrames.count) 个 AX 元素均在窗口内；未按 Return，未触发联网翻译", screenshot: shTr)
Thread.sleep(forTimeInterval: 0.2)

// 7. Notes: G-FOCUS only (no typing: would modify the user's real notes) + Esc
let s7Start = Date()
openURL("oribar://notes")
guard waitUntil(2.0, { oribarWindow(width: 480, height: 360) != nil }) else {
    fail("Notes window did not open")
}
assertFrontmostOribar()
guard waitUntil(1.0, {
    let role = focusedElementRoleAndValue().0
    return role == kAXTextAreaRole || role == kAXTextFieldRole
}) else {
    fail("G-FOCUS: Notes opened without a focused text input (focused role=\(focusedElementRoleAndValue().0))")
}
let shNotes = captureScreen("08_notes_focus.png", caption: "Notes 打开即聚焦编辑区（未输入任何内容）")
sendKey(keyCode: 53)
guard waitUntil(1.0, { oribarWindow(width: 480, height: 360) == nil }) else {
    fail("Notes did not close on Esc")
}
print("PASS: Notes G-FOCUS + Esc (read-only)")
recordStep("Notes 自动聚焦与 Esc 关闭（只读）", start: s7Start, detail: "焦点落在文本输入元素；未向真实笔记写入任何字符", screenshot: shNotes)
Thread.sleep(forTimeInterval: 0.2)

// 8. AI Chat: selected role trait, ⌘2 role switch (guarded), Setup Cancel rollback (never Save), Esc
let s8Start = Date()
openURL("oribar://ai")
guard waitUntil(2.0, { oribarWindow(width: 680, height: 520) != nil }) else {
    fail("AI Chat window did not open (role checks)")
}
assertFrontmostOribar()
Thread.sleep(forTimeInterval: 0.3)
guard let aiWin2 = oribarWindow(width: 680, height: 520), let aiFrame2 = axFrameOf(aiWin2) else {
    fail("AI Chat window lost before role checks")
}
let sidebarMaxX = aiFrame2.minX + 236
guard let roleBefore = selectedRoleTitle(in: aiWin2, sidebarMaxX: sidebarMaxX) else {
    fail("AI Chat: no role row exposes AXSelected=true (default role not highlighted)")
}
sendGuardedKey(keyCode: 19, flags: .maskCommand, requireWindowSize: aiFrame2.size) // ⌘2 (AI Chat verified)
guard waitUntil(1.0, { selectedRoleTitle(in: aiWin2, sidebarMaxX: sidebarMaxX).map { $0 != roleBefore } ?? false }) else {
    fail("AI Chat: ⌘2 did not switch the selected role (still \(roleBefore))")
}
let roleAfter = selectedRoleTitle(in: aiWin2, sidebarMaxX: sidebarMaxX) ?? "?"
let shAI = captureScreen("09_ai_role_switch.png", caption: "AI Chat 默认角色高亮，⌘2 切换角色")
sendGuardedKey(keyCode: 18, flags: .maskCommand, requireWindowSize: aiFrame2.size) // ⌘1 restore

func modelPillTitle(_ win: AXUIElement) -> String? {
    findAXElement(win, matching: { elem, _, _ in
        (axVal(elem, kAXRoleAttribute) as? String) == kAXMenuButtonRole
    }).flatMap { (axVal($0.0, kAXTitleAttribute) as? String) ?? (axVal($0.0, kAXValueAttribute) as? String) }
}
let modelBefore = modelPillTitle(aiWin2) ?? ""
let setupOpeners = ["Set API Key", "配置 API 密钥", "Configure API Key", "OpenAI", "DeepSeek", "Anthropic", "Google Gemini", "Alibaba Bailian"]
var setupDetail = "SKIPPED: setup opener not found"
if let opener = findButton(in: aiWin2, titles: setupOpeners) {
    _ = AXUIElementPerformAction(opener, kAXPressAction as CFString)
    Thread.sleep(forTimeInterval: 0.3)
    guard let preset = findButton(in: aiWin2, titles: ["Use DeepSeek Preset", "使用 DeepSeek 预设"]),
          let cancel = findButton(in: aiWin2, titles: ["Cancel", "取消"]) else {
        fail("AI Provider Setup sheet did not expose Use DeepSeek Preset / Cancel")
    }
    _ = AXUIElementPerformAction(preset, kAXPressAction as CFString)
    Thread.sleep(forTimeInterval: 0.15)
    _ = AXUIElementPerformAction(cancel, kAXPressAction as CFString)
    Thread.sleep(forTimeInterval: 0.3)
    if findButton(in: aiWin2, titles: ["Use DeepSeek Preset", "使用 DeepSeek 预设"]) != nil {
        fail("AI Provider Setup sheet did not close on Cancel")
    }
    let modelAfter = modelPillTitle(aiWin2) ?? ""
    if modelAfter != modelBefore {
        fail("AI Provider Setup Cancel did not roll back (model \(modelBefore) -> \(modelAfter))")
    }
    setupDetail = "Use DeepSeek Preset + Cancel 后模型仍为 \(modelBefore)（未点 Save）"
}
sendKey(keyCode: 53)
guard waitUntil(1.0, { oribarWindow(width: 680, height: 520) == nil }) else {
    fail("AI Chat did not close on Esc (role checks)")
}
print("PASS: AI Chat selected role '\(roleBefore)' -> ⌘2 '\(roleAfter)'; \(setupDetail)")
recordStep("AI Chat 默认角色高亮/⌘2 切换/配置取消回滚/Esc", start: s8Start, detail: "角色 \(roleBefore) → \(roleAfter)；\(setupDetail)", screenshot: shAI)
Thread.sleep(forTimeInterval: 0.2)

// 9. Local Vault: open via oribar://vault (680x480), verify visible + Esc dismiss (read-only)
let s9Start = Date()
openURL("oribar://vault")
guard waitUntil(2.0, { oribarWindow(width: 680, height: 480) != nil }) else {
    fail("Local Vault window (680x480) did not open via oribar://vault")
}
assertFrontmostOribar()
Thread.sleep(forTimeInterval: 0.3)
let shVault = captureScreen("10_vault_window.png", caption: "Local Encrypted Vault 窗口通过 oribar://vault 正常打开（只读校验）")
sendKey(keyCode: 53)
guard waitUntil(1.0, { oribarWindow(width: 680, height: 480) == nil }) else {
    fail("Local Vault window did not close on Esc")
}
print("PASS: Local Vault window open (680x480) + Esc close (read-only)")
recordStep("Local Vault 打开与 Esc 关闭（只读）", start: s9Start, detail: "oribar://vault 打开 680×480 加密保险库窗口并响应 Esc 关闭，零数据写入", screenshot: shVault)
Thread.sleep(forTimeInterval: 0.2)

// 10. BUG-O39: double-clicking clipboard row 2 pastes it straight into the app the clipboard was opened from.
// Zero pollution: the only clipboard rows touched are two UUID-tagged marker rows this step writes, deleted again
// through their own context-menu "Delete" (never ⌘⌫ / Clear). The pasteboard must still equal the run's baseline
// when the step starts; the shell restores it afterwards while Oribar is not running, so it is never re-recorded.
let s10Start = Date()
let s10Name = "剪贴板双击第 2 行直接粘贴进来源 App 的输入框 (BUG-O39)"
let runTmpDir = CommandLine.arguments[4]
let baselinePasteboardDigest = CommandLine.arguments[5]
let oribarSupportDir = NSHomeDirectory() + "/Library/Application Support/Oribar"
let clipboardDBPath = oribarSupportDir + "/Databases/oribar.sqlite3"

func generalPasteboardDigest() -> String {
    // Same digest as the shell's pasteboard_tool, so it compares with the run's baseline.
    var hasher = SHA256()
    for item in NSPasteboard.general.pasteboardItems ?? [] {
        var dict: [String: Data] = [:]
        for type in item.types {
            if let data = item.data(forType: type) { dict[type.rawValue] = data }
        }
        for key in dict.keys.sorted() {
            hasher.update(data: Data(key.utf8))
            hasher.update(data: dict[key] ?? Data())
        }
        hasher.update(data: Data("|item|".utf8))
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

/// Read-only query against Oribar's clipboard database (sqlite3 -readonly, mode=ro).
func clipboardSQL(_ sql: String) -> [String] {
    let p = Process()
    let out = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    p.arguments = ["-readonly", "-cmd", ".timeout 3000", "file:\(clipboardDBPath)?mode=ro", sql]
    p.standardOutput = out
    p.standardError = Pipe()
    guard (try? p.run()) != nil else { return [] }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
}

func settingsWindowAX() -> AXUIElement? {
    (axVal(appAX, kAXWindowsAttribute) as? [AXUIElement])?.first(where: {
        ((axVal($0, kAXTitleAttribute) as? String) ?? "").contains("Settings")
    })
}

/// Settings › General › Permissions: the Accessibility pill's AXValue ("Granted"/"已授权" or "Not granted"/"未授权").
func oribarAccessibilityState() -> String {
    openURL("oribar://settings")
    guard waitUntil(2.0, { settingsWindowAX() != nil }) else {
        fail("Settings window did not open for the Accessibility permission check")
    }
    var state = ""
    // The permission probe runs off the main thread: wait for it to report, up to 3 s.
    _ = waitUntil(3.0) {
        guard let win = settingsWindowAX(),
              let pill = findAXElement(win, matching: { elem, t, f in
                  (axVal(elem, kAXRoleAttribute) as? String) == kAXButtonRole && f.width > 2
                      && (t == "Accessibility" || t == "辅助功能")
              }) else { return false }
        state = (axVal(pill.0, kAXValueAttribute) as? String) ?? ""
        return state == "Granted" || state == "已授权"
    }
    if let win = settingsWindowAX(),
       let close = findAXElement(win, matching: { elem, _, f in
           (axVal(elem, kAXSubroleAttribute) as? String) == kAXCloseButtonSubrole && f.width > 4
       }) {
        clickPoint(CGPoint(x: close.1.midX, y: close.1.midY))
        _ = waitUntil(1.0) { settingsWindowAX() == nil }
    }
    return state
}

/// `waitUntil` for conditions on `NSWorkspace.frontmostApplication`: it only updates while the main run loop runs.
func waitPumpingRunLoop(_ timeout: TimeInterval, _ cond: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if cond() { return true }
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.03))
    }
    return cond()
}

func frontmostPID() -> pid_t? {
    NSWorkspace.shared.frontmostApplication?.processIdentifier
}

func postMouse(_ type: CGEventType, at pt: CGPoint, button: CGMouseButton = .left, clicks: Int64 = 1) {
    guard let e = CGEvent(mouseEventSource: evSource, mouseType: type, mouseCursorPosition: pt, mouseButton: button) else { return }
    e.flags = []
    e.setIntegerValueField(.mouseEventClickState, value: clicks)
    e.post(tap: .cghidEventTap)
}

func clipboardListWindowAX() -> AXUIElement? {
    oribarWindow(width: ClipboardListSize.width, height: ClipboardListSize.height)
}
enum ClipboardListSize { static let width: CGFloat = 400; static let height: CGFloat = 542 }

func clipboardRowFrame(containing text: String) -> CGRect? {
    guard let win = clipboardListWindowAX() else { return nil }
    var texts: [(String, CGRect)] = []
    collectAXTexts(win, out: &texts)
    return texts.first(where: { $0.0.contains(text) && $0.1.height > 0 })?.1
}

/// Deletes the row showing `text` through its context menu "Delete (⌘⌫)" (pressed via AX, never a coordinate guess).
func deleteClipboardRowViaContextMenu(_ text: String) -> Bool {
    guard let row = clipboardRowFrame(containing: text), let win = clipboardListWindowAX(), let winFrame = axFrameOf(win) else {
        return false
    }
    let pt = CGPoint(x: winFrame.midX, y: row.midY)
    postMouse(.mouseMoved, at: pt, button: .right, clicks: 0)
    Thread.sleep(forTimeInterval: 0.05)
    postMouse(.rightMouseDown, at: pt, button: .right)
    Thread.sleep(forTimeInterval: 0.04)
    postMouse(.rightMouseUp, at: pt, button: .right)
    var deleteItem: AXUIElement?
    _ = waitUntil(1.5) {
        deleteItem = findAXElement(appAX, matching: { elem, t, f in
            (axVal(elem, kAXRoleAttribute) as? String) == kAXMenuItemRole && t == "Delete (⌘⌫)" && f.width > 0
        })?.0
        return deleteItem != nil
    }
    guard let deleteItem else {
        sendKey(keyCode: 53) // close whatever menu opened
        return false
    }
    return AXUIElementPerformAction(deleteItem, kAXPressAction as CFString) == .success
}

func pressHotkey(keyCode: CGKeyCode, modifiers: Int) {
    // HotkeyModifiers raw values: command 1, option 2, shift 4, control 8.
    let order: [(Int, CGKeyCode, CGEventFlags)] = [(8, 59, .maskControl), (2, 58, .maskAlternate), (4, 56, .maskShift), (1, 55, .maskCommand)]
    let held = order.filter { modifiers & $0.0 != 0 }
    var flags: CGEventFlags = []
    func post(_ code: CGKeyCode, _ down: Bool) {
        guard let e = CGEvent(keyboardEventSource: evSource, virtualKey: code, keyDown: down) else { return }
        e.flags = flags
        e.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.02)
    }
    for (_, code, flag) in held { flags.insert(flag); post(code, true) }
    post(keyCode, true)
    post(keyCode, false)
    for (_, code, flag) in held.reversed() { flags.remove(flag); post(code, false) }
}

if generalPasteboardDigest() != baselinePasteboardDigest {
    fail("System pasteboard changed before the paste step: an earlier step wrote NSPasteboard.general")
}
let accessibilityState = oribarAccessibilityState()
let configJSON = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: oribarSupportDir + "/config.json")))) as? [String: Any] ?? [:]
let hotkey = configJSON["clipboardHotkey"] as? [String: Any] ?? [:]
let hotkeyCode = hotkey["keyCode"] as? Int ?? -1
let hotkeyMods = hotkey["modifiers"] as? Int ?? 0
let capacity = configJSON["clipboardCapacity"] as? Int ?? 500
let retentionDays = configJSON["clipboardRetentionDays"] as? Int ?? 0
let unpinnedRows = Int(clipboardSQL("SELECT count(*) FROM clipboard_items WHERE is_pinned = 0;").first ?? "") ?? -1
let expiringRows = retentionDays > 0
    ? Int(clipboardSQL("SELECT count(*) FROM clipboard_items WHERE is_pinned = 0 AND last_used_at < \(Date().timeIntervalSince1970 - Double(retentionDays) * 86400 + 900);").first ?? "") ?? -1
    : 0

var s10Blocked: String?
if accessibilityState.isEmpty {
    fail("Settings › Accessibility permission pill exposes no granted state (AXValue empty)")
} else if !(accessibilityState == "Granted" || accessibilityState == "已授权") {
    s10Blocked = "Oribar 未获得「辅助功能」权限（设置页显示 \(accessibilityState)）：macOS 不允许它向其他 App 发送 ⌘V，双击直接粘贴无法验证。请在 系统设置 › 隐私与安全性 › 辅助功能 中允许 /Applications/Oribar.app 后重跑。"
} else if hotkeyCode < 0 || (hotkey["isFnKey"] as? Bool ?? false) || hotkeyMods == 0 {
    s10Blocked = "剪贴板快捷键 \(hotkey) 不是可模拟的「修饰键+按键」组合，无法像用户一样从外部 App 打开剪贴板。"
} else if unpinnedRows < 0 || expiringRows < 0 {
    s10Blocked = "无法只读查询剪贴板数据库 \(clipboardDBPath)，不写入标记行以免误伤历史记录。"
} else if capacity > 0 && unpinnedRows + 2 > capacity {
    s10Blocked = "剪贴板历史已有 \(unpinnedRows) 条未置顶记录（上限 \(capacity)），写入 2 条标记会挤掉最旧的真实记录，已跳过。"
} else if expiringRows > 0 {
    s10Blocked = "有 \(expiringRows) 条未置顶记录即将超过 \(retentionDays) 天保留期，写入标记会触发清理、删除它们，已跳过。"
}

if let reason = s10Blocked {
    print("BLOCKED: \(s10Name): \(reason)")
    blockedReasons.append(reason)
    recordStep(s10Name, status: "BLOCKED", start: s10Start, detail: reason, screenshot: "")
} else {
    let tag = "ORIBARE2E" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)
    let row2Text = "\(tag) second row"   // copied first -> row 2
    let row1Text = "\(tag) first row"    // copied last  -> row 1
    let targetOut = (runTmpDir as NSString).appendingPathComponent("paste_target_out.txt")
    let target = Process()
    target.executableURL = URL(fileURLWithPath: (runTmpDir as NSString).appendingPathComponent("paste_target"))
    target.arguments = [targetOut]
    func markerRowCount() -> Int {
        Int(clipboardSQL("SELECT count(*) FROM clipboard_items WHERE plain_text LIKE '%\(tag)%';").first ?? "") ?? -1
    }
    func removeMarkers() {
        if target.isRunning { target.terminate() }
        guard markerRowCount() != 0 else { return }
        openURL("oribar://clipboard?query=\(tag)")
        _ = waitUntil(2.5) { clipboardRowFrame(containing: row1Text) != nil || clipboardRowFrame(containing: row2Text) != nil }
        for text in [row1Text, row2Text] where clipboardRowFrame(containing: text) != nil {
            _ = deleteClipboardRowViaContextMenu(text)
            _ = waitUntil(1.5) { clipboardRowFrame(containing: text) == nil }
        }
        _ = waitUntil(1.5) { markerRowCount() == 0 }
        sendKey(keyCode: 53)
        _ = waitUntil(1.0) { clipboardListWindowAX() == nil }
    }
    cleanupOnFail = removeMarkers

    do { try target.run() } catch { fail("Paste target app failed to launch: \(error)") }
    guard waitPumpingRunLoop(5.0, { frontmostPID() == target.processIdentifier }) else {
        fail("Paste target app never became the frontmost app")
    }
    for text in [row2Text, row1Text] {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        guard waitUntil(2.0, { clipboardSQL("SELECT count(*) FROM clipboard_items WHERE plain_text = '\(text)';").first == "1" }) else {
            fail("Oribar did not record the copied marker row '\(text)'")
        }
        Thread.sleep(forTimeInterval: 0.15)
    }

    // Open the clipboard with the user's hotkey while the target is frontmost, filter to the two markers.
    pressHotkey(keyCode: CGKeyCode(hotkeyCode), modifiers: hotkeyMods)
    guard waitUntil(2.0, { clipboardListWindowAX() != nil }) else {
        fail("Clipboard hotkey (keyCode \(hotkeyCode), modifiers \(hotkeyMods)) did not open the clipboard list")
    }
    Thread.sleep(forTimeInterval: 0.25)
    sendUnicode(tag, delayUs: 4000)
    var row1Frame: CGRect?
    var row2Frame: CGRect?
    guard waitUntil(2.0, {
        row1Frame = clipboardRowFrame(containing: row1Text)
        row2Frame = clipboardRowFrame(containing: row2Text)
        return row1Frame != nil && row2Frame != nil
    }), let r1 = row1Frame, let r2 = row2Frame, let listFrame = clipboardListWindowAX().flatMap(axFrameOf) else {
        fail("Clipboard list did not show both marker rows for query \(tag)")
    }
    guard r1.midY < r2.midY else {
        fail("Marker rows out of order: '\(row2Text)' (y=\(r2.midY)) should be row 2 below '\(row1Text)' (y=\(r1.midY))")
    }
    let shBefore = captureScreen("11_clipboard_before_double_click.png", caption: "外部输入框获得焦点后用快捷键打开剪贴板，过滤出两条标记，准备双击第 2 行")

    // A real double click on row 2 (click state 1, then 2), like a person.
    let pt = CGPoint(x: listFrame.midX, y: r2.midY)
    postMouse(.mouseMoved, at: pt, clicks: 0)
    Thread.sleep(forTimeInterval: 0.06)
    postMouse(.leftMouseDown, at: pt, clicks: 1)
    Thread.sleep(forTimeInterval: 0.03)
    postMouse(.leftMouseUp, at: pt, clicks: 1)
    Thread.sleep(forTimeInterval: 0.09)
    postMouse(.leftMouseDown, at: pt, clicks: 2)
    Thread.sleep(forTimeInterval: 0.03)
    postMouse(.leftMouseUp, at: pt, clicks: 2)

    var pasted = ""
    let landed = waitUntil(3.0) {
        pasted = (try? String(contentsOfFile: targetOut, encoding: .utf8)) ?? ""
        return pasted.contains(row2Text)
    }
    let shAfter = captureScreen("12_clipboard_double_click_pasted.png", caption: "双击第 2 行后剪贴板自动关闭，内容直接出现在外部输入框光标处（无需再按 ⌘V）")
    guard landed else {
        fail("BUG-O39: double-clicking clipboard row 2 did not paste it into the app it was opened from (target text: \(pasted.debugDescription), pasteboard: \((NSPasteboard.general.string(forType: .string) ?? "nil").debugDescription))")
    }
    guard pasted == row2Text else {
        fail("Double click pasted more than row 2 (target text: \(pasted.debugDescription))")
    }
    guard waitPumpingRunLoop(1.0, { frontmostPID() == target.processIdentifier }) else {
        fail("After the paste the frontmost app is \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "nil"), not the app the clipboard was opened from")
    }
    guard waitUntil(1.0, { clipboardListWindowAX() == nil }) else {
        fail("Clipboard list stayed on screen after the double-click paste")
    }
    print("PASS: double-click on clipboard row 2 pasted '\(row2Text)' into the target app without a manual ⌘V")

    cleanupOnFail = nil
    removeMarkers()
    guard markerRowCount() == 0 else {
        fail("Could not delete the paste step's marker rows (\(markerRowCount()) left for tag \(tag))")
    }
    recordStep(s10Name, start: s10Start, detail: "外部输入框聚焦 → 快捷键打开剪贴板 → 真实双击第 2 行，0.0–3 s 内文字直接出现在输入框（无需手动 ⌘V），剪贴板自动关闭并切回来源 App；两条 UUID 标记行已通过右键菜单删除", screenshot: shAfter.isEmpty ? shBefore : shAfter)
}
Thread.sleep(forTimeInterval: 0.2)

// 5. Zero leaked overlays / floating windows left on screen
let s5Start = Date()
guard waitUntil(0.8, {
    onscreenWindows(forOwnerPID: pid).allSatisfy { w in
        let layer = (w[kCGWindowLayer as String] as? Int) ?? 0
        let h = ((w[kCGWindowBounds as String] as? [String: Any])?["Height"] as? Double) ?? 0
        return layer == 25 && h <= 44
    }
}) else {
    let rem = onscreenWindows(forOwnerPID: pid)
    fail("Leaked Oribar windows on screen: \(rem)")
}
print("PASS: Zero leaked overlays or ghost windows on desktop")
let sh6 = captureScreen("06_desktop_clean.png", caption: "全部关闭后桌面无残留浮窗")
recordStep("桌面残留浮窗零泄漏检查", start: s5Start, detail: "仅剩菜单栏 StatusItem，无幽灵窗口", screenshot: sh6)

guard onScreenWindowsChecked > 0 else {
    fail("On-screen check never saw an Oribar window (\(onScreenChecks) checks)")
}
print("PASS: every Oribar window fully on screen (\(onScreenChecks) checks, \(onScreenWindowsChecked) window observations)")
recordStep("所有 Oribar 窗口完全位于屏幕可见区域内", start: Date(), detail: "\(onScreenChecks) 次检查共观测 \(onScreenWindowsChecked) 个窗口（含每张截图与菜单/AI 面板重开），全部位于可见区域内", screenshot: "")

writeResultJSON()
if !blockedReasons.isEmpty {
    // Exit 2: every check that could run passed, but a step could not be verified on this machine.
    try? blockedReasons.joined(separator: "\n").write(toFile: (runTmpDir as NSString).appendingPathComponent("blocked_reasons.txt"), atomically: true, encoding: .utf8)
    exit(2)
}
SWIFT

# Paste target for the BUG-O39 step: one text view, mirrored to a file on every change (what a chat box receives).
cat > "$TMP_DIR/paste_target.swift" <<'SWIFT'
import AppKit

let outPath = CommandLine.arguments[1]

final class PasteTargetDelegate: NSObject, NSApplicationDelegate, NSTextViewDelegate {
    var window: NSWindow!
    var textView: NSTextView!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let visible = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        window = NSWindow(
            contentRect: CGRect(x: visible.minX + 60, y: visible.maxY - 260, width: 420, height: 160),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.title = "Oribar E2E Paste Target"
        let scroll = NSScrollView(frame: window.contentView!.bounds)
        scroll.autoresizingMask = [.width, .height]
        textView = NSTextView(frame: scroll.bounds)
        textView.isRichText = false
        textView.delegate = self
        scroll.documentView = textView
        window.contentView = scroll
        try? "".write(toFile: outPath, atomically: true, encoding: .utf8)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        NSApp.activate(ignoringOtherApps: true)
    }

    func textDidChange(_ notification: Notification) {
        try? textView.string.write(toFile: outPath, atomically: true, encoding: .utf8)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
// ⌘V reaches a text view only as the Edit › Paste key equivalent: an app without a main menu ignores it.
let mainMenu = NSMenu()
let editItem = NSMenuItem()
let editMenu = NSMenu(title: "Edit")
editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
editItem.submenu = editMenu
mainMenu.addItem(NSMenuItem())
mainMenu.addItem(editItem)
app.mainMenu = mainMenu
let pasteTargetDelegate = PasteTargetDelegate()
app.delegate = pasteTargetDelegate
app.run()
SWIFT

# The paste step leaves its own row on the pasteboard, and Oribar records every pasteboard change it sees. So the
# baseline goes back while Oribar is not running: on launch Oribar adopts the current pasteboard without recording it.
restore_pasteboard_with_oribar_stopped() {
    if [[ "$(pasteboard_tool hash "$TMP_DIR/pb_saved.plist")" == "$H_PB_BEFORE" ]]; then
        return 0
    fi
    echo "==> Restoring the baseline pasteboard while Oribar is stopped (so Oribar does not record it again)..."
    pkill -x Oribar 2>/dev/null || true
    for _ in $(seq 1 50); do
        pgrep -x Oribar >/dev/null 2>&1 || break
        sleep 0.1
    done
    pasteboard_tool restore "$TMP_DIR/pb_saved.plist" >/dev/null
    open -g "$APP_PATH"
    for _ in $(seq 1 50); do
        pgrep -x Oribar >/dev/null 2>&1 && break
        sleep 0.1
    done
    sleep 2
}

swiftc -O "$TMP_DIR/paste_target.swift" -o "$TMP_DIR/paste_target"
swiftc -O "$TMP_DIR/driver.swift" -o "$TMP_DIR/live_e2e_driver"
DRIVER_RC=0
"$TMP_DIR/live_e2e_driver" "$ORIBAR_PID" "$SHOTS_DIR" "$TMP_DIR/driver_result.json" "$TMP_DIR" "$H_PB_BEFORE" || DRIVER_RC=$?
if [[ "$DRIVER_RC" -ne 0 && "$DRIVER_RC" -ne 2 ]]; then
    restore_pasteboard_with_oribar_stopped
    emit_qa_report "FAIL" "live_e2e_driver assertions failed" "" 0
    exit 1
fi

if [[ -n "$PERF_MON_PID" ]]; then
    echo "==> Recording 5s post-E2E cooldown telemetry..."
    PERF_COOL_START="$(python3 -c 'import time; print(f"{time.time():.3f}")')"
    sleep 5
    PERF_COOL_END="$(python3 -c 'import time; print(f"{time.time():.3f}")')"
fi
finalize_perf_telemetry
restore_pasteboard_with_oribar_stopped

echo "==> Verifying user config & preferences zero-pollution..."
H_CONFIG_AFTER="$(hash_or_missing "$CONFIG_FILE")"
H_ORIBAR_AFTER="$(hash_or_missing "$PLIST_ORIBAR")"
H_CLIPROWS_AFTER="$(clipboard_rows_digest)"
H_PB_AFTER="$(pasteboard_tool hash "$TMP_DIR/pb_saved.plist")"
ls -1 "$HOME/Library/Preferences" | sort > "$TMP_DIR/prefs_after.txt"

if [[ "$H_CONFIG_BEFORE" != "$H_CONFIG_AFTER" ]] || [[ "$H_ORIBAR_BEFORE" != "$H_ORIBAR_AFTER" ]]; then
    echo "FAIL: User config/plist SHA-256 changed!" >&2
    emit_qa_report "FAIL" "User config/plist SHA-256 changed!" "" 0 "用户配置与偏好零污染校验" "FAIL" "Oribar/config.json 或 plist SHA-256 发生变化"
    exit 1
fi
if [[ "$H_CLIPROWS_BEFORE" == "SQLITE_ERROR" ]] || [[ "$H_CLIPROWS_AFTER" == "SQLITE_ERROR" ]] || [[ "$H_CLIPROWS_BEFORE" != "$H_CLIPROWS_AFTER" ]]; then
    echo "FAIL: Clipboard history rows (id, updated_at, last_used_at) check failed or changed during the run! (before=$H_CLIPROWS_BEFORE after=$H_CLIPROWS_AFTER)" >&2
    emit_qa_report "FAIL" "Clipboard history rows check failed or changed during live E2E" "" 0 "剪贴板历史行零污染校验" "FAIL" "clipboard_items 的 (id, updated_at, last_used_at) 摘要读取失败或发生变化（before=$H_CLIPROWS_BEFORE after=$H_CLIPROWS_AFTER）"
    exit 1
fi
if [[ "$H_PB_BEFORE" != "$H_PB_AFTER" ]]; then
    echo "FAIL: NSPasteboard.general binary contents changed during the run (restoring baseline)." >&2
    pasteboard_tool restore "$TMP_DIR/pb_saved.plist" >/dev/null 2>&1 || true
    emit_qa_report "FAIL" "NSPasteboard.general changed during live E2E" "" 0 "系统剪贴板二进制零污染校验" "FAIL" "运行期间系统剪贴板全部类型的二进制摘要发生变化（已尝试恢复基线）"
    exit 1
fi
if ! diff -u "$TMP_DIR/prefs_before.txt" "$TMP_DIR/prefs_after.txt"; then
    echo "FAIL: ~/Library/Preferences file list changed!" >&2
    emit_qa_report "FAIL" "~/Library/Preferences file list changed!" "" 0 "用户偏好文件目录零新增校验" "FAIL" "~/Library/Preferences 新增或删除了文件"
    exit 1
fi

if [[ "$DRIVER_RC" -eq 2 ]]; then
    BLOCKED_REASON="$(cat "$TMP_DIR/blocked_reasons.txt" 2>/dev/null || echo "driver reported a step it could not verify")"
    echo "BLOCKED: ${BLOCKED_REASON}" >&2
    emit_qa_report "BLOCKED" "BLOCKED: ${BLOCKED_REASON}" "$BLOCKED_REASON" 0 "用户配置与偏好文件零污染校验" "PASS" "Oribar config.json、plist、剪贴板历史行与系统剪贴板二进制均零污染"
    exit 2
fi
emit_qa_report "PASS" "" "" 1 "用户配置与偏好文件零污染校验" "PASS" "Oribar config.json、plist、剪贴板历史行与系统剪贴板二进制均零污染"
if [[ -f "$RUN_DIR/perf_summary.json" ]]; then
    python3 - "$RUN_DIR/perf_summary.json" <<'PY' || true
import json, sys
p = json.loads(open(sys.argv[1]).read())
b = p.get("baseline") or {}
c = p.get("cooldown") or {}
print(
    f"    Perf advisory (non-blocking): status={p.get('advisory_status')} "
    f"baseline={b.get('avg_cpu_pct', 0)}%/{b.get('phys_mb', 0)}MB "
    f"peak={p.get('peak_proc_cpu_pct', 0)}%/{p.get('peak_phys_mb', 0)}MB "
    f"cooldown={c.get('avg_cpu_pct', 0)}%/{c.get('phys_mb', 0)}MB "
    f"net={p.get('net_mem_delta_mb', 0):+.2f}MB"
)
PY
fi
echo "==> LIVE E2E PASSED (zero user-data pollution)"
