#!/usr/bin/env bash
# Copy the actual distribution into a disposable home. Retain failed evidence.
set -euo pipefail
package=$(realpath "${1:?usage: run-default.sh PACKAGE NEW_OUTPUT}")
out=$(realpath -m "${2:?new output directory required}")
here=$(cd "$(dirname "$0")" && pwd)
shared=${RIME_SHARED_DATA_DIR:-/usr/share/rime-data}
mkdir -m 700 "$out"
mkdir "$out"/{home,profile}
test -f "$package/xhup_flow.runtime-manifest.json"
test -z "$(find "$package" \( -type l -o -name '*.userdb*' -o -name user.yaml -o -name sync -o -name build -o -name xhup_flow.custom.yaml \) -print -quit)"
cp -R "$package/." "$out/profile/"
read -r -a flags <<<"$(pkg-config --cflags --libs rime)"
cc -std=c11 -O2 -Wall -Wextra -Werror "$here/runtime_default.c" "${flags[@]}" -o "$out/probe"
run=(env -i PATH=/usr/bin:/bin LANG=C.UTF-8 HOME="$out/home" TMPDIR="$out/home")
"${run[@]}" rime_deployer --build "$out/profile" "$shared" "$out/profile/build" >"$out/deploy.log" 2>&1
"${run[@]}" "$out/probe" "$out/profile" "$shared" "$here/shape-boundary-space.tsv" 2>&1 | tee "$out/probe.log"
if [[ ${3:-} == --session-only ]]; then
  cc -std=c11 -O2 -Wall -Wextra -Werror "$here/runtime_context_ranker_audit.c" "${flags[@]}" -ldl -o "$out/session"
  for phase in first restart; do
    "${run[@]}" "$out/session" "$shared" "$out/profile" --session-only 2>&1 | tee "$out/session-$phase.log"
    test -z "$(find "$out/profile" -name 'xhup_flow_user.userdb*' -print -quit)"
  done
fi
# Run after the clean-profile checks. This probe toggles a session option
# and may commit a test phrase into this disposable profile.
cc -std=c11 -O2 -Wall -Wextra -Werror "$here/runtime_neural_ranker.c" "${flags[@]}" -o "$out/neural"
"${run[@]}" "$out/neural" "$out/profile" "$shared" 2>&1 | tee "$out/neural.log"
