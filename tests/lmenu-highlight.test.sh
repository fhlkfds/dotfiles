#!/usr/bin/env bash
# The resident lmenu's row highlighting (LmenuPanel.qml highlighted/escaped):
# the emitted styled-text markup, run from the real source under node.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)

if ! command -v node >/dev/null 2>&1; then
  printf 'skip: node not installed, lmenu highlighting not run\n'
  exit 0
fi

node "$repo_root/tests/lmenu-highlight.logic.test.js" \
  "$repo_root/quickshell/.config/quickshell/LmenuPanel.qml"
