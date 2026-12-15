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

    finalize_perf_telemetry

    python3 - "$TMP_DIR/driver_result.json" "$TMP_DIR/report_payload.json" "$RUN_DIR" "$status" "$err_summary" "$blocked_reason" "$T_START" "$extra_step_name" "$extra_step_status" "$extra_step_detail" "$RUN_DIR/perf_summary.json" <<'PY'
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
    if p.terminationStatus == 0 && FileManager.default.fileExists(atPath: outPath) {
        recordedShots.append(ShotRecord(file: filename, caption: caption))
        return filename
    }
    return ""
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

func fail(_ msg: String) -> Never {
    fputs("FAIL: \(msg)\n", stderr)
    let shot = captureScreen("99_failure_state.png", caption: "失败时刻桌面状态截图")
    recordStep("失败异常点", status: "FAIL", start: Date(), detail: msg, screenshot: shot)
    writeResultJSON()
    exit(1)
}

let appAX = AXUIElementCreateApplication(pid)

// 1. Menu Bar StatusItem & Popover lifecycle
let s1Start = Date()
if let extras = axVal(appAX, kAXExtrasMenuBarAttribute) {
    let extrasElem = extras as! AXUIElement
    if let statusBtn = findAXElement(extrasElem, matching: { elem, _, frame in
        let role = axVal(elem, kAXRoleAttribute) as? String
        return role == kAXMenuBarItemRole && frame.width > 4 && frame.height > 4
    }) {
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
            fail("Menu Bar popover did not appear on click")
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

writeResultJSON()
SWIFT

swiftc -O "$TMP_DIR/driver.swift" -o "$TMP_DIR/live_e2e_driver"
if ! "$TMP_DIR/live_e2e_driver" "$ORIBAR_PID" "$SHOTS_DIR" "$TMP_DIR/driver_result.json"; then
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
