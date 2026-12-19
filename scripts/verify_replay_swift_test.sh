#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
    echo "Usage: $0 <swift-test-filter>" >&2
    exit 1
fi

FILTER="$1"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
TARGET_DIR="${ORIBAR_TARGET_DIR:-$REPO_DIR}"
DEFAULT_TEST_REL="Tests/OribarAppTests/ClipboardAndSearchRegressionTests.swift"

# Locate the single HEAD test file that defines `func <FILTER>(` so a historical worktree replay
# only receives that file (other HEAD test files may reference APIs the buggy commit lacks).
resolve_test_file() {
    local name="$1"
    local hit=""
    local candidate
    for candidate in "$REPO_DIR"/Tests/OribarAppTests/*.swift; do
        [[ -f "$candidate" ]] || continue
        if grep -Eq "func[[:space:]]+${name}[[:space:]]*\\(" "$candidate"; then
            if [[ -n "$hit" ]]; then
                echo "ERROR: test '${name}' is defined in more than one file: ${hit#"$REPO_DIR"/} and ${candidate#"$REPO_DIR"/}" >&2
                return 1
            fi
            hit="$candidate"
        fi
    done
    if [[ -n "$hit" ]]; then
        printf '%s\n' "${hit#"$REPO_DIR"/}"
    else
        printf '%s\n' "$DEFAULT_TEST_REL"
    fi
}

if [[ ! "$TARGET_DIR" -ef "$REPO_DIR" ]]; then
    TEST_NAME="${FILTER##*.}"
    TEST_NAME="${TEST_NAME%%(*}"
    TEST_REL="$(resolve_test_file "$TEST_NAME")"
    echo "==> [replay] copying ${TEST_REL} into ${TARGET_DIR}" >&2
    mkdir -p "$(dirname "$TARGET_DIR/$TEST_REL")"
    cp "$REPO_DIR/$TEST_REL" "$TARGET_DIR/$TEST_REL"

    VAULT_TEST="$TARGET_DIR/Tests/OribarAppTests/VaultIntegrationTests.swift"
    if [[ -f "$VAULT_TEST" ]]; then
        /usr/bin/python3 - "$VAULT_TEST" <<'VAULT_PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
txt = p.read_text(encoding="utf-8")
old = "        let matched = try #require(results.first(where: { $0.category == .vault && $0.title == \"Acme Cloud 内部测试账号\" }))"
new = "        let matchedCandidate: SearchItem? = results.first { $0.category == .vault && $0.title == \"Acme Cloud 内部测试账号\" }\n        let matched = try #require(matchedCandidate)"
if old in txt:
    p.write_text(txt.replace(old, new, 1), encoding="utf-8")
VAULT_PY
    fi
fi

if [[ -z "${DEVELOPER_DIR:-}" ]] && ! swift --version >/dev/null 2>&1; then
    if [[ -d "/Library/Developer/CommandLineTools" ]]; then
        export DEVELOPER_DIR="/Library/Developer/CommandLineTools"
    fi
fi

EXTRA_TEST_FLAGS=()
ACTIVE_DEV_DIR="${DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null || true)}"
CLT_FW="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
CLT_USRLIB="/Library/Developer/CommandLineTools/Library/Developer/usr/lib"
if [[ "$ACTIVE_DEV_DIR" == "/Library/Developer/CommandLineTools" && -d "${CLT_FW}/Testing.framework" ]]; then
    EXTRA_TEST_FLAGS+=(-Xswiftc -F -Xswiftc "$CLT_FW" -Xlinker -F -Xlinker "$CLT_FW" -Xlinker -rpath -Xlinker "$CLT_FW" -Xlinker -rpath -Xlinker "$CLT_USRLIB")
fi

REPLAY_TEST_LOG="$(mktemp /tmp/oribar_replay_test.XXXXXX)"
trap 'rm -f "$REPLAY_TEST_LOG"' EXIT
set +e
# ${arr[@]+"${arr[@]}"}: macOS /bin/bash 3.2 treats an empty array as unbound under `set -u` (Xcode toolchain).
swift test --package-path "$TARGET_DIR" ${EXTRA_TEST_FLAGS[@]+"${EXTRA_TEST_FLAGS[@]}"} --filter "$FILTER" 2>&1 | tee "$REPLAY_TEST_LOG"
RC=${PIPESTATUS[0]}
set -e
if [[ "$RC" -eq 0 ]] && ! grep -Eq 'Test run with [1-9][0-9]* tests?' "$REPLAY_TEST_LOG"; then
    echo "FAIL: swift test exited 0 without executing any Swift Testing tests" >&2
    exit 1
fi
exit "$RC"
