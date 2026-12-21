#!/usr/bin/env bash
# Run on a clean image before installing librime-plugin-lua.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "${2:?usage: run-missing-lua.sh PACKAGE NEW_OUTPUT}")
status=0
"$here/run-default.sh" "${1:?missing package}" "$out" || status=$?
test "$status" = 1
grep -q '^FAIL install or enable librime-plugin-lua, then redeploy$' "$out/probe.log"
! grep -q '^PASS ' "$out/probe.log" || exit 1
echo 'PASS the unmodified installer probe rejected the missing Lua plugin'
