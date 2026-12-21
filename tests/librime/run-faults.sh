#!/usr/bin/env bash
# Run the very same shipping probe on broken copies of a known-good deployment.
set -euo pipefail
source_dir=$(realpath "${1:?usage: run-faults.sh DEFAULT_RUN NEW_OUTPUT}")
out=$(realpath -m "${2:?new output directory required}")
here=$(cd "$(dirname "$0")" && pwd)
shared=${RIME_SHARED_DATA_DIR:-/usr/share/rime-data}
mkdir -m 700 "$out"
test "$(grep -c '^PASS ' "$source_dir/probe.log")" = 9
read -r -a flags <<<"$(pkg-config --cflags --libs rime)"
cc -std=c11 -Wall -Wextra -Werror -O2 "$here/runtime_joint.c" "${flags[@]}" -ldl -o "$out/fault"
run=(env -i PATH=/usr/bin:/bin LANG=C.UTF-8 HOME="$out" TMPDIR="$out")
for failure in query stale-decision initialization projection model prefixes page; do
  user="$out/$failure"
  mkdir "$user"
  # Keep the original learning settings, never the good run's choices.
  for file in "$source_dir/profile"/*; do
    case $(basename "$file") in *.userdb*|user.yaml|sync) continue ;; esac
    cp -R "$file" "$user/"
  done
  lua="$user/lua/xhup_flow"
  case "$failure" in
    query)
      sed -i '/^function M.search(/a\  if #raw > 1 then error("synthetic query error") end' "$lua/joint_decoder.lua" ;;
    stale-decision)
      sed -i '/^function M.func(input, segment, env)/a\  if #input > 1 then return end' "$lua/native_tail.lua" ;;
    initialization) printf 'return {}\n' >"$lua/joint_decoder.lua" ;;
    projection) mv "$user/build/xhup_flow_alias_projection.reverse.bin" "$out/projection.bin" ;;
    page) for part in "$lua"/data/prefix_*.lua; do printf 'return {}\n' >"$part"; done ;;
    prefixes) printf 'return {}\n' >"$lua/data/mixed_prefixes.lua" ;;
    model) printf 'return {}\n' >"$lua/data/joint_scores.lua" ;;
  esac
  rc=0
  "${run[@]}" "$source_dir/probe" "$user" "$shared" "$here/shape-boundary-space.tsv" > "$user/negative.log" 2>&1 || rc=$?
  test "$rc" = 1
  grep -q '^FAIL no fresh joint result' "$user/negative.log"
  if [[ "$failure" == stale-decision ]]; then
    grep -q '^PASS q ' "$user/negative.log"
    grep -q '^FAIL no fresh joint result at key 2' "$user/negative.log"
  elif [[ "$failure" == page ]]; then
    "${run[@]}" "$out/fault" "$user" "$shared" --damaged-page > "$user/repair.log" 2>&1
  else
    "${run[@]}" "$out/fault" "$user" "$shared" --damaged-runtime > "$user/repair.log" 2>&1
  fi
  echo "PASS shipping probe rejected $failure"
done
