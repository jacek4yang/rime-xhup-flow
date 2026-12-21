# XHUP Flow 3.0.0 on Linux

The [Mint 22.3 amd64 installer](https://github.com/jacek4yang/rime-xhup-flow/releases/download/xhup-flow-v3.0.0/xhup-flow-input-method-v3.0.0-linux-mint-22.3-amd64.deb) installs the input method. Open **XHUP Flow Input Method**, choose **Install or repair**, and follow the Fcitx5 prompt if it appears. Wait for **Joint decoding verified**, then type `jqunihc` and Space. See the [installation and rollback guide](../install-guide.zh-CN.md).

The [Linux record](linux.json) covers the 15 checks on the rebuilt release. It covers default asynchronous GTK3 input on X11 once Rime is selected and ready. Two immediate restart trials failed outside that scope. See [the traces below](#cold-start-and-restart). Windows, macOS and Android remain **UNVERIFIED**. No v2.1.0 exception applies.

## Build identity

- [Release source](https://github.com/jacek4yang/rime-xhup-flow/commit/a319a46314af3dab92e8f636a81a98d415ce7051) is `a319a46314af3dab92e8f636a81a98d415ce7051`. [#266](https://github.com/jacek4yang/rime-xhup-flow/pull/266) implemented the product. [#267](https://github.com/jacek4yang/rime-xhup-flow/pull/267) prepared the stable build.
- [CI](https://github.com/jacek4yang/rime-xhup-flow/actions/runs/50834187499), [Full Regression](https://github.com/jacek4yang/rime-xhup-flow/actions/runs/50834195299) and [Product Packaging](https://github.com/jacek4yang/rime-xhup-flow/actions/runs/50834179344) target that same source. Release publication verifies the source from the packaging run. The separate evidence commit does not change the software.
- The [public RC](https://github.com/jacek4yang/rime-xhup-flow/releases/tag/xhup-flow-v3.0.0-rc.1) came from `56d1b77fd48fd02536040596293be087847d88b6` in [run 50829772568](https://github.com/jacek4yang/rime-xhup-flow/actions/runs/50829772568). All 15 assets were downloaded again. The RC installer passed a clean Mint desktop installation. The release candidate and final installers have different bytes.

| File | SHA-256 |
| --- | --- |
| 3.0.0 build manifest | `6d22f8418c0868d55fc12ab5622777bf9e02c3f738f28943ce656b2297f2e17a` |
| 3.0.0 Mint input method DEB | `605400ba77f85120b711c0d9318a15375bce52b095a4f78b387855cbe1f9d3ae` |
| 3.0.0 portable Rime ZIP | `d3a171aa1366d2476d6700bc6f228a2b3338043d8f1f4dc93b0becd6a02d3582` |
| 3.0.0 runtime manifest | `a1aba9a1163fcac1d2fd274251be6a05ad54a9535d4c3699f145ecf9a6ba6765` |
| 3.0.0-rc.1 Mint input method DEB | `4316a702c104cb576fffe764bf4dc95063b6403ca2c456a7dded75d3599f3205` |

The Mint DEB is unsigned. Verify the hash before installation. The Android practice packages carry the release signature. Trainer was absent during all first-use input tests.

## Baseline and controls

The [first regression](https://github.com/jacek4yang/rime-xhup-flow/commit/1977a49) installed the public v2.1.0 ZIP in a fresh profile. The probe rejected all nine inputs at the first key because joint decoding did not run. The [budgets](https://github.com/jacek4yang/rime-xhup-flow/commit/ca6c770) preceded the joint-only implementation. The pre-change tip `0225af2415ae193132ebdfe796c9f97a253e6bbc` only changed release policy and documentation since v2.1.0. There was no newer runtime to substitute.

The historical control used [v2.1.0](https://github.com/jacek4yang/rime-xhup-flow/releases/tag/xhup-flow-v2.1.0) at `25ccb5cc422356f51c1826c0c729a989f8336d43`. The [reference file](../../tests/quality/joint-budgets.json) records the ZIP, build and runtime hashes. The final commit [7e8c1a55](https://github.com/jacek4yang/rime-xhup-flow/commit/7e8c1a55df55b2a4fddf5c17b63d7a9f5e98a0ec) of [#258](https://github.com/jacek4yang/rime-xhup-flow/pull/258) left joint decoding off by default. On `dnirx` the historical native control selected a genuine sentence. The explicitly enabled historical control selected a genuine phrase covering all five keys. The two texts differ. [Package results](packages.json) include the initial failing test, both controls, the release probe decisions and the fault checks.

The unmodified 3.0 package must return a new joint decision for each prefix. The probe checks the serial, raw span, source, actual selected text, literal Space, drained commit queue and empty composition. For example, `dnirx` needs five decisions and a lattice winner over all five keys. The same probe rejects an injected stale receipt at key two even after key one succeeds. Missing Lua is tested separately on the CI host before installing that plugin.

The evaluation data only enter the measurement process. The old control used six workers and the new build used ten. Every old outcome also matched a separate earlier run. Each sample begins with empty composition. Seven lexical data sections have identical content hashes in the two packages. The quality comparison freezes empty learning state on both sides. Only the old probe selects a decoder. The diagnostic copy inspects the search graph after scoring has finished. It cannot influence the initial ranks or commits. Installation, fault and learning tests use separate profiles.

## Desktop checks

Three disposable Mint 22.3 Cinnamon installations used the system package installer, its dependency dialog, the installed application launcher and the per-user setup window. The tests used synthetic profiles with no private text. On the new desktop, choosing Fcitx5 required signing out and back in. Setup continued and tested the installed engine. [Setup after a successful Space commit](mint.png) shows the learning status. The [desktop record](desktop.json) contains versions, commits and rollback digests.

In Xed, the new, v1.0.0 and v2.1.0 profiles each completed 13 cases before and 13 after restarting Fcitx5. The [six literal Space cases](../../tests/librime/shape-boundary-space.tsv) also ran on the GTK TextView probe with explicit checks for early commit, exact output and empty final preedit. These tests cover [#151](https://github.com/jacek4yang/rime-xhup-flow/issues/151) and [#223](https://github.com/jacek4yang/rime-xhup-flow/issues/223).

- On the long phrase from [#150](https://github.com/jacek4yang/rime-xhup-flow/issues/150), type a trailing `d`, delete it, then type `de` and Space. The saved result includes the final character. This exercises the scenario on Linux. Weasel still needs device testing.
- For `jqunihcd`, three Page Down presses and item 2 selected the decoded prefix. The [remaining d](partial.png) combined with `e` to show [the final choices](tail.png). Only Space completed the sentence. Local history and menu size can change the item number.
- Additional trials deleted and retyped the shape boundary, edited the middle of `jqunihc`, paged, switched to ASCII and back, and committed a Chinese comma. The first three `gvyt` choices were U+89C4 U+7EA6, U+9C91 and U+5F52 U+7EA6.

A v2 upgrade was interrupted by terminating setup during a pending transaction. The next launch restored the original files before retry. Both migrated desktops retained their other two schemes, switcher shortcuts, sync settings and synthetic dictionaries. Both GUI rollbacks restored the original exports byte for byte. A separate repair after a later edit named the conflicting file and left it untouched. Uninstall retained that file, a custom page size and a YAML comment. System package removal left those edits in place.

### Learning

Mint's distribution Lua binding lacks the bounded writer. The wizard reported `bounded_api_unavailable` and both migrated databases survived. The same installer on stock Xubuntu 26.04.1 with Fcitx5 5.1.19, Fcitx5-Rime 5.1.13, librime 1.16.1 and Lua 5.4.8 enabled writing. Mousepad selection 3 for `jqunihc` created one entry with native code `jqui nihc` at tick 1. After restarting Fcitx5 it appeared first. Selecting it with Space raised the count and tick to 2. Restoring a native backup to an empty profile changed only its user identifier. The original export was byte-identical after removing the scheme. [The regression driver](../../tests/librime/run_joint_regression.py) also checks zero quota, disabled learning, prior records and exactly-once writes.

## Cold start and restart

The repository owner confirmed the scope of acceptance after seeing both failures. [Issue #219](https://github.com/jacek4yang/rime-xhup-flow/issues/219) stays open. No run in this table uses synchronous GTK delivery. There is no decoder override.

| Scenario | Observed result |
| --- | --- |
| Original `--cold-control-burst`, GTK3 TextView after deployment | 6/6. The reset preceded `q`. Rime produced an exact decision, GTK showed preedit, Space committed U+53BB once and preedit cleared. |
| Mint Xed, immediate input on forced restart, new install | FAIL. Space arrived 333 ms before the ready notification. Xed saved literal `q` and a space. |
| Same immediate input after v1 upgrade | FAIL. Reset followed the `q` request by 4.545 ms. Preedit appeared and cleared. Xed saved only a space. |
| Same immediate input after v2 upgrade | 1/1. Xed saved U+53BB. |
| Mint Xed, selected Rime and confirmed readiness after restart | 5/5 per profile, 15/15 total. Each trace shows one commit and cleared preedit. |

[GTK trace](cold-burst.tsv) includes an overloaded development failure, a repeat, the RC and the stable package. The public RC also once wrote a literal `q` and space immediately after restart. [Mint restart events](mint-restart.tsv) show elapsed microseconds relative to Escape and the saved text as a JSON string. A parser error affected nine additional recordings. Their events were recovered from the isolated bus captures and labeled `CAPTURE_ERROR`. They do not contribute to the 15 passes.

To reproduce on a disposable desktop, focus a saved Xed text file, restart Fcitx5 with `fcitx5 -r -d` and switch to Rime with Ctrl+Space if needed. The immediate variant starts the burst after the Rime add-on loads without waiting for the switch or deployment to finish. For the normal variant, confirm Rime is the current input method. If maintenance was announced, wait for the ready notification. Send Escape, Ctrl+A, BackSpace and `q` in succession, then Space. Verify both the commit and the saved file. The driver used `xdotool key --clearmodifiers Escape ctrl+a BackSpace` followed directly by `xdotool type --clearmodifiers --delay 100 q`.

For daily use, wait for the wizard or Rime to finish. If the menu disappears after a control burst, retype the first key and confirm a candidate is visible before pressing Space.

## Reachability and ranking

[Coverage](coverage.json) identifies the 16 partitions. They checked 141,138 legacy codes, 197,719 mappings, 2,959 protected first choices, 1,301,434 extended entries and 1,000 open entries. There were no missing mappings, protected rank violations, duplicate targets or selection failures. The [rank diff](rank-changes.tsv) contains 3,282 clean and 3,285 learned rank changes. Selection itself had zero failures.

The [policy](../../rime/lua/xhup_flow/joint_policy.lua) keeps the longest valid span per text, preserves assigned first choices, then uses verified boundaries, context, frequency and local selections. A standalone four-key character and a direct word compete on the same lexical scale. A supported direct word gets half a bit of evidence. This applies to all such collisions, including `gvyt`. Partial spans stay available for selection and retain the unconsumed input.

The [paired evaluation](../../tests/quality/paired_joint.py) used empty read-only history and [fixed inputs](fixtures.json). The first number in each cell is v2.1.0 with joint decoding on. The second is the rebuilt 3.0.0. The final column counts new exact Space successes and former successes that were lost.

| Source and input | Cases | Exact Space | Top 1 | Top 3 | Page of 5 | Within 256 | Won / lost |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| PUD full | 350 | 321 / 324 | 321 / 324 | 338 / 340 | 343 / 344 | 344 / 346 | 3 / 0 |
| PUD shortest | 350 | 191 / 204 | 191 / 204 | 253 / 263 | 274 / 277 | 309 / 311 | 14 / 1 |
| PUD alternating | 350 | 267 / 273 | 267 / 273 | 301 / 313 | 316 / 324 | 321 / 329 | 8 / 2 |
| GSDSimp phonetic | 9,691 | 2,856 / 2,967 | 2,856 / 2,967 | 3,968 / 3,989 | 4,436 / 4,420 | 5,270 / 5,258 | 136 / 25 |
| HK phonetic | 1,034 | 488 / 503 | 488 / 503 | 633 / 638 | 687 / 689 | 779 / 778 | 18 / 3 |
| All | 11,775 | 4,123 / 4,271 | 4,123 / 4,271 | 5,493 / 5,543 | 6,056 / 6,054 | 7,023 / 7,022 | 179 / 31 |

The input mix is dominated by phonetic-only text. It does not estimate any individual's accuracy. Space and top 1 were measured independently. Both versions drained all commits, and input and edit checks reported zero failures. A wrong target after Space is a miss even if a different valid phrase committed. The independent [native corpus check](../../tests/quality/run_native_corpus.py) also observed 986 reachable targets in 1,050 cases and zero failures in 13,337 checks.

[Scores by mode and length](scores.tsv), [individual changes](changes.tsv) and [miss causes](summary.json) include all losses. The frozen margin was one percentage point per source and mode for each metric. Every mode stayed within it. The largest changes warrant a closer look.

- All 31 lost exact Space targets still appear deeper in the menu. All 49 lost deep targets were pruned. The first page gained 96 cases and lost 98. Deep search gained 48 and lost 49.
- The 100 HK examples of at least 16 characters lost four top-three and four first-page hits. The four first-page losses moved from 3 to 7, 2 to 17, 4 to 6 and 2 to 17. This is a ranking regression in a small length group. Its deep loss is a different item.
- A failed lexical reconstruction in the diagnostic graph distinguishes missing source evidence from missing segmentation. The measured first-choice misses in 3.0.0 include 967 missing segmentations, 3,786 pruned paths and 2,751 lower-ranked targets. No miss was attributed to absent lexical evidence or failure to commit.

## Speed and editing cost

All times below are milliseconds. The test host ran Ubuntu 26.04.1 on an i5-1240P with 38 GiB of RAM, librime 1.16.1 and the stock distribution Lua plugin. Each comparison used the same hardware, lexical data, five-item menu, enabled learning and hints, and an initially empty user history. Desktop VMs were off and other audit workers paused during timing. The API test used CPU 2 and the isolated frontend test used CPUs 0-7. Each alternated order over four pairs. Each process ran three sustained rounds. Results use the median of the four nearest-rank percentiles. [Latency data](latency.json) include each trial, environment and event hashes.

| Scope | p50 | p95 | p99 | Startup | Peak RSS (KiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Frozen joint reference | 5.648 | 9.960 | 11.627 | 97.847 | 67,952 |
| Frozen API target | 5.648 | 9.960 | 11.627 | 108.000 | 75,000 |
| API, historical joint control | 5.871 | 10.494 | 12.072 | 138.766 | 67,776 |
| API, 3.0.0 matched settings | 2.049 | 3.128 | 3.640 | 71.197 | 54,622 |
| API, 3.0.0 untouched distribution profile | 2.140 | 3.247 | 3.769 | 35.693 | 54,194 |
| Fcitx5, historical joint control | 7.414 | 11.987 | 12.621 | 12,795.989 | 1,069,668 |
| Fcitx5, 3.0.0 | 2.663 | 3.682 | 4.286 | 12,611.524 | 1,069,738 |

API startup covers process initialization and session creation. Fcitx5 timing measures dispatch to the client panel on D-Bus. It excludes display painting. Its startup and peak memory include deploying a fresh profile. A repeated login does not necessarily trigger this work. Full deployment still needed about 1 GiB of peak memory.

| Workload | API before p50 / p95 / p99 | API after | Panel before | Panel after |
| --- | --- | --- | --- | --- |
| Short | 2.297 / 6.105 / 6.105 | 0.877 / 8.434 / 8.434 | 3.062 / 4.001 / 4.001 | 1.323 / 2.479 / 2.479 |
| Mixed | 2.879 / 3.565 / 3.960 | 1.295 / 2.654 / 3.769 | 3.494 / 4.298 / 4.900 | 1.508 / 2.605 / 4.770 |
| Long | 4.592 / 11.576 / 12.734 | 2.276 / 3.493 / 4.154 | 5.859 / 11.308 / 13.088 | 3.028 / 4.478 / 5.156 |
| Long stream | 7.080 / 10.553 / 11.091 | 2.071 / 2.732 / 3.009 | 8.108 / 12.026 / 12.840 | 2.732 / 3.570 / 3.757 |
| Backspace | 6.925 / 10.402 / 11.866 | 1.994 / 2.666 / 2.834 | 8.063 / 12.061 / 12.845 | 2.693 / 3.504 / 3.794 |
| Middle edit | 3.274 / 3.997 / 4.345 | 1.521 / 2.292 / 2.390 | 3.454 / 3.885 / 3.885 | 1.407 / 1.646 / 1.646 |

The overall targets passed. There is a cold-key cost. The first API request rose from 0.228 to 8.434 ms in matched trials. The short-code p95 increased by 2.329 ms. Combined startup and first request fell from 138.994 to 79.497 ms. Warm API rounds fell from 5.827 / 10.469 / 12.386 to 2.037 / 3.090 / 3.434 ms. The unmodified distribution profile had a 6.194 ms first key and the same visible output as the matched 3.0.0 run.

The release changes ranking. In each 1,188-event API pair, 939 observations changed, with no changes in raw input, handling or menu size. Among 942 panel events per pair, 855 displayed a different menu and 90 changed the first item. The raw input and normalized preedit matched on every event. All four trials within each frontend version agreed. The [scripted editing workload](../../tests/librime/editing_effort.py) committed 56 characters in 15 cases on both versions. Its last selection moved from key 4 to key 3. Per 100 characters both needed 260.714 keystrokes including 5.357 extra selections, 3.571 backspaces and 5.357 paging keys. These are scripted costs. Human typing speed was not measured.

[Profiles](profile.json) cover development builds with instrumentation. At 128 keys, p95 allocation calls to first page fell from 14,284 to 3,062 and dictionary lookups from 31 to 5. [Optimization comparisons](optimizations.tsv) show the successive joint builds, including intermediate slowdowns. Compare the two sides within a row. Host load, round counts and intervening functional changes differ across rows. Every speed-only comparison required zero observable differences. The last two optimizations also matched full menus on 792 events apiece. The release was timed separately without profiling.

## Repeat the checks

Use the product revision above in a clean Linux test environment with the distribution Lua plugin. Check both releases against their public checksums. Extract the two ZIPs into `OLD` and `NEW`. Use empty output paths. The [quality fixture scripts](../../tests/quality) take pinned public PUD, GSDSimp and HK inputs. Prepare `PUD` as the reference `all.tsv` and `SCALE` as the directory holding `gsdsimp.tsv` and `hk.tsv`. The JSON evidence includes their hashes. Keep those inputs out of the package directory.

```sh
mkdir -m 700 "$OUT"
bash tests/librime/run-default.sh "$NEW" "$OUT/default"
bash tests/librime/run-faults.sh "$OUT/default" "$OUT/faults"
python3 tests/librime/run_joint_regression.py \
  --deployed "$OUT/default/profile" --output "$OUT/edit" \
  --shared-data-dir /usr/share/rime-data
python3 tests/quality/paired_joint.py "$OLD" "$NEW" "$PUD" "$SCALE" "$OUT/quality" --workers 10
python3 tests/librime/measure_runtime.py --distribution \
  --deployed "$OUT/default/profile" --output "$OUT/api" \
  --plugin "$PLUGIN" --learning on --quick-hint on \
  --trials 4 --repetitions 3 --sustained
python3 tests/librime/measure_fcitx.py --prefix "$PREFIX" \
  --output "$OUT/frontend" --pairs 4 --rounds 3 --before "$OLD" --after "$NEW"
python3 tests/librime/run_gtk_fcitx.py --prefix "$PREFIX" \
  --package "$NEW" --output "$OUT/gtk" --cold-control-burst --trace-input
```

`PLUGIN` is the path to the distribution's `librime-lua.so`. `PREFIX` points to the Fcitx5 installation under test. Run the last two commands inside a disposable desktop environment. Tracing is for artificial test sessions only. For the complete static audit, follow the pinned [Full Regression run](../../.github/workflows/full-regression.yml) and collect every partition.
