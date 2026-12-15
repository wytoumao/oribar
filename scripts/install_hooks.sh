#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"
chmod +x .githooks/pre-push scripts/*.sh scripts/*.py 2>/dev/null || true
git config core.hooksPath .githooks
echo "Installed .githooks (core.hooksPath=.githooks) in $REPO_ROOT"
