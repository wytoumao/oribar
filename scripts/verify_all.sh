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
    RUN_DIR="$REPO_DIR/qa-reports/$(date +%Y%m%d_%H%M%S)_${SHORT_SHA}_live-e2e"
    TMP_JSON="$(mktemp /tmp/oribar_blocked_report.XXXXXX.json)"
    python3 - "$RUN_DIR" "$TMP_JSON" "$T_START" "$PREFLIGHT_OUT" <<'PY'
import json
import sys
import time
from pathlib import Path

run_dir, out_json, t_start, preflight = sys.argv[1], Path(sys.argv[2]), float(sys.argv[3]), sys.argv[4]
payload = {
    "project": "oribar",
    "kind": "live-e2e",
    "run_dir": run_dir,
    "status": "BLOCKED",
    "elapsed_sec": max(0.0, time.monotonic() - t_start),
    "total_cost_usd": 0.0,
    "steps": [
        {"name": "静态检查与 Swift 单测 (verify_static.sh)", "status": "PASS", "elapsed_sec": 0.0, "detail": "全部 Swift 测试与静态护栏通过", "screenshot": ""},
        {"name": "真机桌面权限与锁屏状态预检", "status": "BLOCKED", "elapsed_sec": 0.0, "detail": f"Preflight={preflight}（在签名/替换 /Applications/Oribar.app 前拦截）", "screenshot": ""},
    ],
    "screenshots": [],
    "cost_rows": [],
    "notes": [
        "前置检查已在 build_app.sh 与替换 /Applications/Oribar.app 之前阻断，现有应用未受影响。",
    ],
    "blocked_reasons": [
        f"真机桌面预检未满足 ({preflight})。请解锁 Mac 屏幕，若系统弹出 'Oribar Local Dev' 钥匙串签名或辅助功能/屏幕录制授权请点允许，再重跑 ./scripts/verify_all.sh。",
    ],
    "manual_verify": [
        f"在 Mac 解锁且桌面可见时，在仓库根目录 {Path(run_dir).resolve().parent.parent} 执行 `./scripts/verify_all.sh`。",
    ],
    "error_summary": f"BLOCKED: Live desktop preflight failed ({preflight})",
}
out_json.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding="utf-8")
PY
    python3 "$SCRIPT_DIR/qa_report.py" --emit-from-json "$TMP_JSON"
    rm -f "$TMP_JSON"
    exit 2
}
echo "    Preflight OK: $PREFLIGHT_OUT"

echo "==> [3/5] Building & signing ./build/Oribar.app (release)..."
"$SCRIPT_DIR/build_app.sh" release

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
