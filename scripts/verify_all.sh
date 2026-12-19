#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_DEST="/Applications/Oribar.app"
SKIP_LIVE=0

for arg in "$@"; do
    case "$arg" in
        --skip-live) SKIP_LIVE=1 ;;
        *)
            echo "Usage: $0 [--skip-live]" >&2
            exit 1
            ;;
    esac
done

cd "$REPO_DIR"
SHORT_SHA="$(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo 'nogit')"
T_START="$(python3 -c 'import time; print(f"{time.monotonic():.3f}")')"

echo "==> [1/5] Running static & unit regression tests (./scripts/verify_static.sh)..."
"$SCRIPT_DIR/verify_static.sh"

if [[ "$SKIP_LIVE" == "1" ]]; then
    echo "==> [2/5] Skipped live desktop preflight & E2E (--skip-live)."
    "$SCRIPT_DIR/build_app.sh" release
    RUN_DIR="$REPO_DIR/qa-reports/$(date +%Y%m%d_%H%M%S)_${SHORT_SHA}_selftest"
    SHOTS_DIR="$RUN_DIR/screenshots"
    mkdir -p "$SHOTS_DIR"
    "$REPO_DIR/build/Oribar.app/Contents/MacOS/Oribar" --self-test-capture "$SHOTS_DIR"
    TMP_JSON="$(mktemp /tmp/oribar_selftest_report.XXXXXX.json)"
    python3 - "$RUN_DIR" "$SHOTS_DIR" "$TMP_JSON" "$T_START" <<'PY'
import json
import sys
import time
from pathlib import Path

run_dir = sys.argv[1]
shots_dir = Path(sys.argv[2])
out_json = Path(sys.argv[3])
t_start = float(sys.argv[4])

shots = [
    {"file": p.name, "caption": f"离线 --self-test-capture 渲染截图: {p.stem}"}
    for p in sorted(shots_dir.glob("*.png"))
]
payload = {
    "project": "oribar",
    "kind": "selftest",
    "run_dir": run_dir,
    "status": "PARTIAL",
    "elapsed_sec": max(0.0, time.monotonic() - t_start),
    "total_cost_usd": 0.0,
    "steps": [
        {"name": "静态检查与 Swift 单测 (verify_static.sh)", "status": "PASS", "elapsed_sec": 0.0, "detail": "Swift test + 密钥/核心护栏通过", "screenshot": ""},
        {"name": "构建签名 Release 包 (build_app.sh)", "status": "PASS", "elapsed_sec": 0.0, "detail": "产物 ./build/Oribar.app", "screenshot": ""},
        {"name": "离线界面截图捕获 (--self-test-capture)", "status": "PASS", "elapsed_sec": 0.0, "detail": f"捕获 {len(shots)} 张离线 PNG", "screenshot": shots[0]["file"] if shots else ""},
        {"name": "真机桌面 AX/CGEvent Live E2E", "status": "BLOCKED", "elapsed_sec": 0.0, "detail": "因传入 --skip-live 跳过，未写入 .live-e2e.passed", "screenshot": ""},
    ],
    "screenshots": shots,
    "cost_rows": [],
    "notes": ["使用 --skip-live 运行：仅覆盖静态检查与离线界面截图渲染，未覆盖真机桌面交互，未覆盖 /Applications/Oribar.app。"],
    "blocked_reasons": ["命令行传入 --skip-live，跳过真机桌面 E2E；不计作完整发布通过（未写入 .live-e2e.passed）。"],
    "manual_verify": ["需不带 --skip-live 运行 ./scripts/verify_all.sh 完成真机桌面闭环。"],
    "error_summary": "",
}
out_json.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")
PY
    python3 "$SCRIPT_DIR/qa_report.py" --emit-from-json "$TMP_JSON"
    rm -f "$TMP_JSON"
    echo "==> NOTE: /Applications/Oribar.app was NOT overwritten because --skip-live was passed."
    exit 0
fi

# Writes a BLOCKED live-e2e report for a gate that stopped before /Applications was touched.
emit_blocked_report() {
    local step_name="$1" detail="$2" reason="$3" summary="$4"
    local run_dir tmp_json
    run_dir="$REPO_DIR/qa-reports/$(date +%Y%m%d_%H%M%S)_${SHORT_SHA}_live-e2e"
    tmp_json="$(mktemp /tmp/oribar_blocked_report.XXXXXX)"
    python3 - "$run_dir" "$tmp_json" "$T_START" "$step_name" "$detail" "$reason" "$summary" <<'PY'
import json
import sys
import time
from pathlib import Path

run_dir, out_json, t_start = sys.argv[1], Path(sys.argv[2]), float(sys.argv[3])
step_name, detail, reason, summary = sys.argv[4:8]
payload = {
    "project": "oribar",
    "kind": "live-e2e",
    "run_dir": run_dir,
    "status": "BLOCKED",
    "elapsed_sec": max(0.0, time.monotonic() - t_start),
    "total_cost_usd": 0.0,
    "steps": [
        {"name": "静态检查与 Swift 单测 (verify_static.sh)", "status": "PASS", "elapsed_sec": 0.0, "detail": "全部 Swift 测试与静态护栏通过", "screenshot": ""},
        {"name": step_name, "status": "BLOCKED", "elapsed_sec": 0.0, "detail": detail, "screenshot": ""},
    ],
    "screenshots": [],
    "cost_rows": [],
    "notes": [
        "本次在替换 /Applications/Oribar.app 之前阻断，现有应用未受影响。",
    ],
    "blocked_reasons": [reason],
    "manual_verify": [
        f"处理上述原因后，在仓库根目录 {Path(run_dir).resolve().parent.parent} 执行 `./scripts/verify_all.sh`。",
    ],
    "error_summary": summary,
}
out_json.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")
PY
    python3 "$SCRIPT_DIR/qa_report.py" --emit-from-json "$tmp_json"
    rm -f "$tmp_json"
}

echo "==> [2/5] Checking live desktop preflight BEFORE signing or modifying $APP_DEST..."
PREFLIGHT_OUT="$(swift - <<'SWIFT'
import ApplicationServices
import CoreGraphics
import Foundation

let ax = AXIsProcessTrusted()
let sr = CGPreflightScreenCaptureAccess()
let sess = CGSessionCopyCurrentDictionary() as? [String: Any]
let locked = (sess?["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
print("AX=\(ax) SR=\(sr) LOCKED=\(locked)")
if !ax || !sr || locked {
    exit(2)
}
SWIFT
)" || {
    echo "BLOCKED: Live desktop preflight failed ($PREFLIGHT_OUT)." >&2
    echo "Action required: Unlock Mac screen, click Always Allow if codesign prompts for 'Oribar Local Dev', and grant Accessibility + Screen Recording permissions, then re-run ./scripts/verify_all.sh." >&2
    echo "Existing $APP_DEST was left untouched." >&2
    emit_blocked_report \
        "真机桌面权限与锁屏状态预检" \
        "Preflight=${PREFLIGHT_OUT}（在签名/替换 /Applications/Oribar.app 前拦截）" \
        "真机桌面预检未满足 (${PREFLIGHT_OUT})。请解锁 Mac 屏幕，若系统弹出 'Oribar Local Dev' 钥匙串签名或辅助功能/屏幕录制授权请点允许，再重跑 ./scripts/verify_all.sh。" \
        "BLOCKED: Live desktop preflight failed (${PREFLIGHT_OUT})"
    exit 2
}
echo "    Preflight OK: $PREFLIGHT_OUT"

# A permission / keychain prompt on screen steals clicks and keys, so the E2E would fail for the wrong reason.
DIALOG_RC=0
DIALOG_OUT="$(swift "$SCRIPT_DIR/system_dialogs.swift" 2>&1)" || DIALOG_RC=$?
if [[ "$DIALOG_RC" -ne 0 ]]; then
    if [[ "$DIALOG_RC" -eq 3 ]]; then
        DIALOG_REASON="屏幕上有系统弹窗: ${DIALOG_OUT}。请人工处理弹窗后重跑 ./scripts/verify_all.sh。"
    else
        DIALOG_REASON="系统弹窗检测器执行失败 (exit ${DIALOG_RC}): ${DIALOG_OUT}"
    fi
    echo "BLOCKED: system dialog preflight (exit ${DIALOG_RC}):" >&2
    echo "$DIALOG_OUT" >&2
    echo "Existing $APP_DEST was left untouched." >&2
    emit_blocked_report "真机桌面系统弹窗预检" "${DIALOG_OUT}" "$DIALOG_REASON" "BLOCKED: ${DIALOG_REASON}"
    exit 2
fi
echo "    No system dialog on screen."

echo "==> [3/5] Building & signing ./build/Oribar.app (release)..."
"$SCRIPT_DIR/build_app.sh" release

# macOS ties permissions to the designated requirement. An ad-hoc one is just the cdhash of this build, so every
# rebuild looks like a new app and all permission prompts come back.
DESIGNATED_REQ="$(codesign -d -r - "$REPO_DIR/build/Oribar.app" 2>/dev/null | grep 'designated =>' || true)"
if ! grep -Eq 'certificate|anchor' <<<"$DESIGNATED_REQ"; then
    REQ_REASON="构建产物的 designated requirement 不是基于证书的 (${DESIGNATED_REQ:-无})：ad-hoc 签名会在每次构建后重置 macOS 授权并重新弹窗。请确认钥匙串里有可用的 'Oribar Local Dev' 代码签名身份后重跑。"
    echo "BLOCKED: build is not certificate-signed: ${DESIGNATED_REQ:-no designated requirement}" >&2
    echo "Existing $APP_DEST was left untouched." >&2
    emit_blocked_report "构建产物签名身份校验" "${DESIGNATED_REQ:-无 designated requirement}" "$REQ_REASON" "BLOCKED: ${REQ_REASON}"
    exit 2
fi
echo "    Designated requirement: $DESIGNATED_REQ"

echo "==> [4/5] Running --self-test-capture on ./build/Oribar.app..."
RUN_DIR="$REPO_DIR/qa-reports/$(date +%Y%m%d_%H%M%S)_${SHORT_SHA}_live-e2e"
SELFTEST_DIR="$(mktemp -d /tmp/oribar_selftest.XXXXXX)"
BACKUP_DIR="$(mktemp -d /tmp/oribar_app_backup.XXXXXX)"
INSTALLED_NEW=0
restore_or_cleanup() {
    if [[ "$INSTALLED_NEW" == "1" ]] && [[ -d "$BACKUP_DIR/Oribar.app" ]]; then
        echo "==> Restoring previous $APP_DEST from backup after failure..." >&2
        pkill -x Oribar || true
        sleep 1
        rm -rf "$APP_DEST"
        cp -R "$BACKUP_DIR/Oribar.app" "$APP_DEST"
        open "$APP_DEST" || true
    fi
    rm -rf "$SELFTEST_DIR" "$BACKUP_DIR"
}
trap restore_or_cleanup EXIT

"$REPO_DIR/build/Oribar.app/Contents/MacOS/Oribar" --self-test-capture "$SELFTEST_DIR"

if [[ -d "$APP_DEST" ]]; then
    cp -R "$APP_DEST" "$BACKUP_DIR/Oribar.app"
fi

echo "==> [5/5] Deploying candidate build to $APP_DEST and running live desktop E2E..."
pkill -x Oribar || true
sleep 1
rm -rf "$APP_DEST"
cp -R "$REPO_DIR/build/Oribar.app" "$APP_DEST"
INSTALLED_NEW=1
codesign --verify --deep --strict "$APP_DEST"
open "$APP_DEST"
sleep 2
pgrep -xl Oribar

ORIBAR_QA_RUN_DIR="$RUN_DIR" "$SCRIPT_DIR/run_live_e2e.sh"
INSTALLED_NEW=0

echo "==> verify_all.sh PASSED (static + unit + self-test + live E2E verified)"
