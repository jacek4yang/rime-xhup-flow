# Runtime/deployment resource policy

The joint decoder examines up to 128 raw keys per segment. Further keys stay
in the composition. Each offset admits up to 256 lexical edges of up to 32
keys. The production search retains up to 16 states per offset and preserves
seven recent prefix endpoints. It reuses an interior beam only after
rechecking all incoming edges, including their shape and spellings. Terminal
decisions and local choice evidence are recomputed for each query.

The exact table is exhausted separately from the lexical shortlist inside
the same policy to preserve original spellings. The policy compares full
spans before shorter ones, protects assigned first choices, then ranks
and deduplicates. Some work for shorter spans is postponed until requested.
Budget exhaustion is visible through the volatile status. There is no
independent native or static menu.

Session memory holds up to 512 strings of 256 bytes each. Persistence uses
a separate update quota. Dictionary search, startup and frontend scheduling
have separate costs. [Frozen joint measurements and budgets](../tests/quality/joint-budgets.json)
specify the performance reference and quality margins.

## One runtime compiled table

Both the learning provider and read-only lookup use `xhup_flow_user`; the persisted
database keeps its existing name and is never replaced by deployment.
Its source imports the complete `xhup_flow_flow.dict.yaml`, preserving every
word/code/weight and encoder relationship. The default deployment graph therefore
uses the static `xhup_flow` table, its alias projection and this native table; separately
compiling `xhup_flow_flow.table.bin` duplicates unused content.

The historical `xhup_flow_flow.schema.yaml` compiler helper remains an owned
source file for upgrade compatibility and explicit research use, but is no longer
a schema dependency or selected scheme. Existing old compiled files are not
silently deleted; they may remain on disk until normal user-managed cleanup.
No shared user files or learning databases are removed. Fresh deployment must
not produce the unused table.

`run-deploy-audit.sh` tests the actual `rime_deployer --build` graph (no manual
dictionary construction), requires the used tables, rejects the duplicate,
reports exact compiled bytes and sampled peak RSS, and exercises the public scheme.
Focused audit fixtures likewise do not manufacture the unused compiled table.

## Historical local measurements before 3.0

Linux x86_64, librime 1.16.1, distro Lua git20250707; isolated debug CLI build.
The byte-bound generated package passed all 14 package tests, real deployment,
Flow/Static smoke, 129-check replay with learning off/on/restart, 19 extended
checks, exact single-writer counts and quota refusal.

- Debug generation: 34.58 s wall time; 610,652 KiB peak RSS (`time -v`).
- Actual deployment: sampled peak RSS 1,048,572 KiB.
- Static table: 4,453,796 bytes.
- One native table: 39,755,260 bytes; native prism 16,019,772 bytes and reverse
  dictionary 14,022,704 bytes.
- The unused Flow compiled table is absent. All logical source vocabulary remains.

These observations came from one run with concurrent local workloads. No measured memory
saving equal to a removed file's size is inferred.

## Measurement and budget interpretation

Trainer consumes a build-time immutable package/cache rather than regenerating
the dictionary during management/status. Developer generation and first deployment
remain separate, potentially memory-intensive operations. No low-memory guarantee
or Windows/macOS timing result is inferred from a Linux test. Record source
revision, exact package hashes, runtime/plugin versions, CPU/RAM, build profile,
cold/warm state and repetitions alongside generator/deployer/runtime measurements.

Older numbers in performance-baseline.md are historical comparisons, not a
current release budget or proof of absence of regression. The final release
report must use current byte-bound artifacts and measured tails/resource peaks;
do not tune a pass threshold after seeing one favorable run.
