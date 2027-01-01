# Offline neural ranking

Both 3.1.0 packages enable neural ranking by default. Existing
overrides still apply. You can turn it off without changing how
session memory or native learning works.

## Try it

Use a compatible librime-lua frontend and the package built from this
version. For a manual Rime profile, follow INSTALL.md in the portable
package. Back up your configuration, keep your custom patches and merge
the schema list. Do not replace an installer-managed profile with a
portable one. The portable profile keeps session memory but does not
enable native dictionary learning.

Open the Rime schema switcher and toggle neural ranking. The option
name is neural_ranker. In a fresh session on the tested Linux build,
type xiybln. With standard ranking, the first candidate ends in U+804A.
With neural ranking, it ends in U+4E86. The existing lcui preference
is unchanged. Commit as usual. Personal or session evidence may affect
the result. Toggle the switch off to return to standard ordering.

To keep standard ranking across restarts, verify that the eighth switch in your
installed xhup_flow.schema.yaml is named neural_ranker. Append the
following entry to the existing patch mapping in xhup_flow.custom.yaml,
or create the file as shown if absent. Redeploy after editing.

```yaml
patch:
  switches/@7/reset: 0
```

Do not create a second patch mapping. On an older v2 scheme position
7 was session memory. Migrate old switch patches by name before using
this layout. To undo the preference, remove only this entry and
redeploy. Remove it before reverting to an older scheme.

## Behavior and limits

One fixed ReLU and an affine readout compare at most five full-span
candidates after native scoring and before session preferences. Only
the winner and first candidate swap. Scores, dictionary contents and
learning settings stay unchanged. The option skips clipped input,
remaining segments after a prefix choice, codes of up to three keys,
protected or
learned heads, user rewards, missing evidence and leading native ties.
Short abbreviations can also spell a single shaped character. Keeping
the native head preserves the phrase on lui. The standalone lcui rule
retains priority. Final score ties keep order.

The scorer reuses the existing alias reverse index. It keeps at most
128 dictionary feature values for one-, two- or three-character strings
in the translator's read-only cache. It does not share a cache between
sessions or persist input, scores or model updates. No network service
or additional dictionary is required. Existing session and native
learning settings apply independently.

The model is small and can make mistakes. Generated-input evaluations found both gains
and losses, with uncertainty on full codes. A full-code spelling can
also be a valid mixed-code sequence. A correction can displace a wanted
first choice. It cannot recover a target outside the head.

## Build and test without installing

Run these commands from the source checkout on Linux with the normal
Rust, Lua and librime development dependencies. The test uses a fresh
temporary Rime profile.

```sh
work=$(mktemp -d)
cargo run --locked -p xhup-cli -- generate rime --session-only --output "$work/portable"
bash tests/librime/run-default.sh "$work/portable" "$work/test" --session-only
python3 tests/release/rime_archive.py create "$work/portable" "$work/xhup-flow-rime-v3.1.0.zip"
```

The native switch test checks both directions, the first-five set,
per-session isolation, backspace and commit in the actual Lua plugin.
