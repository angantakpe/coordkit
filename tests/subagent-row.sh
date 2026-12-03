#!/usr/bin/env bash
# Runs the Claude Code mod tests. They need a `claude` CLI that can load mods.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if ! command -v claude >/dev/null 2>&1 || ! claude plugin test --help >/dev/null 2>&1; then
  echo "subagent row mod: SKIPPED (no claude CLI with 'plugin test')"
  exit 0
fi

claude plugin test "$ROOT/plugins/coordkit"
echo "subagent row mod: ok"
