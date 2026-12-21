# Runtime capability evidence in XHUP Flow 3

The read-only `xhup-cli doctor` command checks files and reports the limits of
its evidence. A successful command confirms installation preconditions only.
A missing Lua plugin blocks Chinese input. Repair the package and redeploy
or roll back. Learning can pause independently.

`xhup-cli::runtime_capabilities` records Available, Unavailable or Unknown and
the evidence source for each observation. Only a runtime observation can
establish a live capability. Missing evidence stays Unknown.

| Capability | Evidence |
|---|---|
| `lua_payload` | A plugin file was found on disk |
| `lua_registered` | The current librime process registered Lua |
| `lua_filter_active` | A real query executed the filter |
| `live_evidence_provider` | The query used the installed lexical indexes |
| `contextual_decoder` | An observation verified contextual decoding |
| `learning_configured` | The deployed schema configures local learning |
| `storage_writable` | An isolated write succeeded |
| `joint_result_verified` | A fresh joint decision matches this query and its selected candidate |

`live_flow_infrastructure_ready` requires registered Lua, a live filter,
lexical evidence and a verified joint result. Storage and learning have
their own checks. Passing observations expire when a subsequent query
fails. A contradiction such as a verified joint result without registered
Lua is rejected before the observation is applied.

The default integration test deploys a clean copy of the distribution,
checks changes to the per-query decision, matches the selected text and
span, then checks the actual commit. A damaged decoder must fail that
same test. The Mint installer also checks a private Fcitx5 input context
for real single-key and mixed menus before announcing readiness. It cancels
both compositions. It never selects a training example in the user's
dictionary. Release qualification still requires matching source,
artifact hashes and platform receipts.
