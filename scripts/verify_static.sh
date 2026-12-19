#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_DIR"

if [[ -z "${DEVELOPER_DIR:-}" ]] && ! swift --version >/dev/null 2>&1; then
    if [[ -d "/Library/Developer/CommandLineTools" ]]; then
        export DEVELOPER_DIR="/Library/Developer/CommandLineTools"
    fi
fi

SWIFT_TEST_CONFIG="${SWIFT_TEST_CONFIG:-debug}"
SWIFT_TEST_CMD=(swift test -c "${SWIFT_TEST_CONFIG}")
if [[ -n "${SWIFT_TEST_NO_PARALLEL:-}" ]]; then
    SWIFT_TEST_CMD+=(--no-parallel)
fi
ACTIVE_DEV_DIR="${DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null || true)}"
CLT_FW="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
CLT_USRLIB="/Library/Developer/CommandLineTools/Library/Developer/usr/lib"
if [[ "$ACTIVE_DEV_DIR" == "/Library/Developer/CommandLineTools" && -d "${CLT_FW}/Testing.framework" ]]; then
    SWIFT_TEST_CMD+=(-Xswiftc -F -Xswiftc "$CLT_FW" -Xlinker -F -Xlinker "$CLT_FW" -Xlinker -rpath -Xlinker "$CLT_FW" -Xlinker -rpath -Xlinker "$CLT_USRLIB")
fi
echo "==> [1/4] Running Swift unit & integration tests (${SWIFT_TEST_CMD[*]})..."
SWIFT_TEST_LOG="$(mktemp /tmp/oribar_verify_static_test.XXXXXX)"
trap 'rm -f "$SWIFT_TEST_LOG"' EXIT
# Streams like `2>&1 | tee`; a run that goes silent is sampled, killed and reported instead of hanging the gate.
python3 "$SCRIPT_DIR/test_watchdog.py" --log "$SWIFT_TEST_LOG" -- "${SWIFT_TEST_CMD[@]}"
if ! grep -Eq 'Test run with [1-9][0-9]* tests?' "$SWIFT_TEST_LOG"; then
    echo "FAIL: swift test exited 0 without executing any Swift Testing tests!" >&2
    exit 1
fi

echo "==> [2/4] Checking static secret & privacy hygiene guards..."
# Generic open-source hygiene only: no personal names, emails or brand strings live in this repo.
# Optional private extras (never committed): gitignored .privacy-denylist.local (one ERE per line)
# and/or the ORIBAR_EXTRA_DENY_REGEX environment variable.
HYGIENE_PY='
import os, re, subprocess, sys

SECRET_RE = re.compile(
    r"AKIA[0-9A-Z]{16}|xox[baprs]-|github_" "pat_|gh[po]_[A-Za-z0-9]{20,}"
    r"|AIza[0-9A-Za-z_-]{20,}|sk-[A-Za-z0-9]{20,}|BEGIN [A-Z ]*PRIVATE" " KEY"
)
HOME_RE = re.compile(r"/Users/([A-Za-z0-9._-]+)")
SAFE_HOMES = {"demo", "developer", "Shared", "example", "runner", "user"}

extra = []
if os.path.isfile(".privacy-denylist.local"):
    for line in open(".privacy-denylist.local", encoding="utf-8"):
        line = line.strip()
        if line and not line.startswith("#"):
            extra.append(line)
if os.environ.get("ORIBAR_EXTRA_DENY_REGEX"):
    extra.append(os.environ["ORIBAR_EXTRA_DENY_REGEX"])
extra_re = re.compile("|".join("(?:%s)" % e for e in extra), re.I) if extra else None

files = subprocess.check_output(["git", "ls-files", "-z"]).decode().split("\0")
bad = 0
for f in files:
    if not f or not os.path.isfile(f):
        continue
    data = open(f, "rb").read()
    if b"\0" in data:
        continue
    for n, line in enumerate(data.decode("utf-8", "replace").splitlines(), 1):
        hit = None
        if SECRET_RE.search(line):
            hit = "secret pattern"
        elif any(m.group(1) not in SAFE_HOMES for m in HOME_RE.finditer(line)):
            hit = "developer home path"
        elif extra_re and extra_re.search(line):
            hit = "local denylist"
        if hit:
            print("%s:%d: %s" % (f, n, hit))
            bad = 1
sys.exit(bad)
'
if ! python3 -c "$HYGIENE_PY"; then
    echo "FAIL: Secret or privacy-sensitive pattern detected in tracked files!" >&2
    exit 1
fi

echo "==> [3/4] Checking forceShow* overlay popovers are paired with real-event interactive tests..."
# A `forceShowX` flag lets SelfTestCaptureRunner snapshot a self-drawn `.overlay` popover without clicking it, so
# its open / outside-click / Esc / hide-show lifecycle is never exercised (BUG-O34). Every such flag that gates an
# `.overlay` must be named by an `interactive-pair: <View>.<flag>` marker on a test that drives real events.
FORCE_SHOW_PY='
import pathlib, re, sys

pairs = []
for path in sorted(pathlib.Path("Sources/OribarUI").glob("*.swift")):
    lines = path.read_text(encoding="utf-8").splitlines()
    owner = None
    for idx, line in enumerate(lines):
        decl = re.match(r"\s*(?:public |internal |fileprivate |private )?struct (\w+)", line)
        if decl:
            owner = decl.group(1)
        gate = re.search(r"\bif \w+ \|\| (forceShow\w+)\b", line)
        if gate and owner and any(".overlay" in prev for prev in lines[max(0, idx - 3):idx]):
            pairs.append((str(path), idx + 1, owner + "." + gate.group(1)))

tests = "\n".join(p.read_text(encoding="utf-8") for p in sorted(pathlib.Path("Tests").rglob("*.swift")))
bad = 0
for path, line, key in pairs:
    if ("interactive-pair: " + key) not in tests:
        print("%s:%d: %s gates a self-drawn .overlay popover but no test carries \"interactive-pair: %s\"" % (path, line, key, key))
        bad = 1
print("    %d forceShow* overlay popover(s) checked" % len(pairs))
sys.exit(bad)
'
if ! python3 -c "$FORCE_SHOW_PY"; then
    echo "FAIL: forceShow* overlay popover without a paired real-event interactive test (see BUG-O34)." >&2
    exit 1
fi

echo "==> [4/4] Checking core-change-requires-test guard..."
if [[ -n "${VERIFY_DIFF_BASE:-}" ]]; then
    CHANGED="$(git diff --name-only "${VERIFY_DIFF_BASE}"..HEAD)"
    CORE_CHANGED="$(printf '%s\n' "$CHANGED" | grep -E '^(Sources/|Package\.swift$)' || true)"
    TEST_CHANGED="$(printf '%s\n' "$CHANGED" | grep -E '^(Tests/|scripts/verify_|scripts/run_live_e2e)' || true)"
    COMMIT_MSGS="$(git log --format=%B "${VERIFY_DIFF_BASE}"..HEAD)"
    if [[ -n "$CORE_CHANGED" && -z "$TEST_CHANGED" ]] && ! grep -q '^No-Test-Reason:' <<<"$COMMIT_MSGS"; then
        echo "FAIL: Core Swift files changed without adding/updating tests:" >&2
        printf '%s\n' "$CORE_CHANGED" >&2
        echo "Add a test under Tests/ (or include 'No-Test-Reason: <reason>' in commit message for pure refactor/docs)." >&2
        exit 1
    fi
fi

echo "==> oribar verify_static.sh PASSED"
