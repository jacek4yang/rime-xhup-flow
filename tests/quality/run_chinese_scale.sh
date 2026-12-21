#!/usr/bin/env bash
# Replay the frozen fixtures in fresh copies of synthetic, learning-off deployments.
set -euo pipefail
if [[ $# -ne 6 ]]; then
  echo "usage: $0 BEFORE_DEPLOYED AFTER_DEPLOYED SHARED_DIR PREPARED_DIR LUA_PLUGIN NEW_OUTPUT_DIR" >&2
  exit 2
fi
before=$(realpath "$1")
after=$(realpath "$2")
shared=$(realpath "$3")
prepared=$(realpath "$4")
plugin=$(realpath "$5")
out=$(realpath -m "$6")
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[[ "$out/" != "$before/"* && "$out/" != "$after/"* && "$out/" != "$prepared/"* ]]
for user in "$before" "$after"; do
  [[ -f "$user/build/xhup_flow.schema.yaml" ]]
  # No symlinks, existing user state or externally sourced snapshots in this runner.
  if [[ -n "$(find "$user" \( -type l -o -name '*.userdb*' -o -name user.yaml -o -name sync \) -print -quit)" ]]; then
    echo "refusing non-isolated deployment" >&2; exit 2
  fi
done
mkdir "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -a "$before" "$work/before"
cp -a "$after" "$work/after"
# shellcheck disable=SC2207
flags=($(pkg-config --cflags --libs rime))
build_replay() {
  cc -std=c11 -O2 -Wall -Wextra -Werror -c "$here/../librime/$1.c" \
    $(pkg-config --cflags rime) -o "$work/$2.o"
  c++ -std=c++17 -O2 -Wall -Wextra -Werror "$here/../librime/candidate_match.cc" \
    "$work/$2.o" "${flags[@]}" -ldl -o "$work/$2"
}
build_replay runtime_chinese_scale production
if [[ $(sha256sum "$before/xhup_flow.runtime-manifest.json" | cut -d ' ' -f1) == 477114bb22aa355e06677cbbb4dfe31b7cf6443e966dbde3a1dcdb570ab4d64f ]]; then
  build_replay history/v210_scale historical
fi
export XHUP_LUA_LIBRARY="$plugin"
for side in before after; do
  (
    executable=production
    if [[ $side == before && -x $work/historical ]]; then executable=historical; fi
    for corpus in gsdsimp hk; do
      "$work/$executable" "$work/$side" "$shared" "$prepared/$corpus.tsv" "$out/$side-$corpus.deep" \
        >"$out/$side-$corpus.tsv" 2>"$out/$side-$corpus.log"
    done
  ) &
  if [[ "$side" == before ]]; then before_pid=$!; else after_pid=$!; fi
done
wait "$before_pid"
wait "$after_pid"
if [[ -n "$(find "$work" -name '*.userdb*' -print -quit)" ]]; then
  echo "unexpected user dictionary was created" >&2; exit 2
fi
python3 "$here/summarize_chinese_scale.py" "$prepared" "$out" "$out/summary.json"
