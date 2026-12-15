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

if [[ "$(cd "$TARGET_DIR" && pwd)" != "$(cd "$REPO_DIR" && pwd)" ]]; then
    TEST_NAME="${FILTER##*.}"
    TEST_NAME="${TEST_NAME%%(*}"
    TEST_REL="$(resolve_test_file "$TEST_NAME")"
    echo "==> [replay] copying ${TEST_REL} into ${TARGET_DIR}" >&2
    mkdir -p "$(dirname "$TARGET_DIR/$TEST_REL")"
    cp "$REPO_DIR/$TEST_REL" "$TARGET_DIR/$TEST_REL"
fi

if [[ -z "${DEVELOPER_DIR:-}" ]] && ! swift --version >/dev/null 2>&1; then
    if [[ -d "/Library/Developer/CommandLineTools" ]]; then
        export DEVELOPER_DIR="/Library/Developer/CommandLineTools"
    fi
fi

swift test --package-path "$TARGET_DIR" --filter "$FILTER"
