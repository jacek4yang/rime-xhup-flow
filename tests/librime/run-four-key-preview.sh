#!/usr/bin/env bash
# Compile the actual deploy graph in a disposable Rime configuration, then
# compare every existing static exact-code menu and probe committed words.
set -euo pipefail

base=${1:?"usage: $(basename "$0") <Rime package> <four-key overlay> [case TSV]"}
overlay=${2:?"usage: $(basename "$0") <Rime package> <four-key overlay> [case TSV]"}
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
shared=${RIME_SHARED_DATA_DIR:-/usr/share/rime-data}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir "$work/user"
cp "$base"/*.yaml "$work/user/"
cp "$script_dir/fixtures/xhup_flow_static.schema.yaml" "$work/user/"
cp "$overlay"/*.yaml "$work/user/"
cp -r "$shared" "$work/shared"
awk '
  /^schema_list:/ {in_block=1; next}
  in_block && /^[^[:space:]#]/ {in_block=0}
  !in_block {print}
' "$work/shared/default.yaml" > "$work/prelude"
mv "$work/prelude" "$work/shared/default.yaml"
printf 'schema_list:\n  - schema: xhup_flow_static\n  - schema: xhup_four_key\n' >> "$work/shared/default.yaml"
cat > "$work/user/default.custom.yaml" <<'YAML'
patch:
  schema_list:
    - schema: xhup_flow_static
    - schema: xhup_four_key
YAML

rime_deployer --build "$work/user" "$work/shared"
test -s "$work/user/build/xhup_four_extra.table.bin"

# shellcheck disable=SC2207
flags=($(pkg-config --cflags --libs rime))
cc -std=c11 -O2 -Wall -Wextra -Werror "$script_dir/runtime_four_key_preview.c" "${flags[@]}" -o "$work/replay"
{
  awk -F '\t' 'NF == 3 && $2 ~ /^[a-z]+$/ {print $2}' \
    "$base"/xhup_flow_{words,chars,shortcuts,word_shortcuts,fixed_first_shortcuts}.dict.yaml | LC_ALL=C sort -u
  cat "${3:-$script_dir/four_key_preview_cases.tsv}"
} > "$work/probes.tsv"

"$work/replay" "$work/user" "$work/shared" < "$work/probes.tsv"
