//! Qualification bound to fresh versioned payload bytes and same-source workflow proofs.
use super::{
    AcceptanceManifest, CheckState, Violation, check_stable_with_platform_policy, provenance,
};
use serde::{Deserialize, Serialize};
use std::fs;
use std::io::Read;
use std::path::Path;

/// Versioned strict policy; historical platform waivers cannot qualify new builds.
pub const POLICY: &str = "full-platform-rebuilt-release-v1";
const ONE_PLATFORM: &str = "one-platform-rebuilt-release-v1";
const V210_POLICY: &str = "owner-approved-runtime-only-v2.1.0";
const V210_SOURCE: &str = "25ccb5cc422356f51c1826c0c729a989f8336d43";
const V210_SEAL: &str = "a14d6c70e2acc959ce98a4fdc4969387a1f6f55b21c865bdb97f3c9e8d07f64c";
const V210_KNOWN_LIMITATION: &str = "https://github.com/jacek4yang/rime-xhup-flow/issues/219";

fn is_v210_exception(a: &Authorization, context: &Context<'_>) -> bool {
    a.policy == V210_POLICY
        && a.version == "2.1.0"
        && a.accepted_rc == "2.1.0-rc.1"
        && a.source_commit == V210_SOURCE
        && a.build_manifest_sha256 == V210_SEAL
        && a.approved_by == "jacek4yang"
        && a.repository == "jacek4yang/rime-xhup-flow"
        && context.actor == "jacek4yang"
        && context.repository == a.repository
        && context.source == V210_SOURCE
        && context.version == "2.1.0"
        && (a.ci_run, a.runtime_run, a.package_run) == (48845830102, 48845790497, 48856261888)
        && a.limitations
            .iter()
            .any(|item| item.contains(V210_KNOWN_LIMITATION))
}

fn v210_defers(platform: &str, check: &str, state: CheckState) -> bool {
    state == CheckState::Unverified
        || (state == CheckState::Fail && platform == "linux" && check == "flow_sentence_input")
}

/// Reviewed release decision. It does not manufacture any PASS evidence.
#[derive(Debug, Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Authorization {
    pub schema_version: u32,
    pub policy: String,
    pub version: String,
    pub accepted_rc: String,
    pub source_commit: String,
    pub build_manifest_sha256: String,
    pub repository: String,
    pub approved_by: String,
    pub approved_at: String,
    pub rationale: String,
    pub limitations: Vec<String>,
    pub ci_run: u64,
    pub runtime_run: u64,
    pub package_run: u64,
}

/// Independently supplied values from the publishing workflow, not the decision JSON.
pub struct Context<'a> {
    pub version: &'a str,
    pub source: &'a str,
    pub artifacts: &'a Path,
    pub proofs: &'a Path,
    pub repository: &'a str,
    pub actor: &'a str,
}

#[derive(Deserialize)]
struct Owner {
    login: String,
}
#[derive(Deserialize)]
struct Repository {
    full_name: String,
    owner: Owner,
}
#[derive(Deserialize)]
struct Run {
    id: u64,
    run_attempt: u64,
    status: String,
    conclusion: Option<String>,
    head_sha: String,
    head_branch: String,
    path: String,
    event: String,
    repository: Repository,
}
#[derive(Deserialize)]
struct Job {
    name: String,
    status: String,
    conclusion: Option<String>,
    head_sha: String,
    run_id: u64,
}
#[derive(Deserialize)]
struct Jobs {
    total_count: usize,
    jobs: Vec<Job>,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Coverage {
    version: u32,
    revision: String,
    run: String,
    plan_sha256: String,
    partitions_completed: u64,
    rows: CoverageRows,
    joint: Option<JointCoverage>,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct JointCoverage {
    mappings: u64,
    protected: u64,
    rank_changes_sha256: String,
    changed: Changed,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Changed {
    clean: u64,
    learned: u64,
    selected: u64,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct CoverageRows {
    #[serde(rename = "static")]
    static_rows: u64,
    extended: u64,
    open: u64,
}

fn require(condition: bool, message: &str) -> Result<(), String> {
    if condition {
        Ok(())
    } else {
        Err(message.to_owned())
    }
}
fn read_json<T: for<'de> Deserialize<'de>>(path: &Path) -> Result<T, String> {
    let limit = 4 * 1024 * 1024;
    let metadata = fs::symlink_metadata(path).map_err(|e| format!("{}: {e}", path.display()))?;
    require(
        metadata.is_file()
            && !metadata.file_type().is_symlink()
            && metadata.len() > 0
            && metadata.len() <= limit,
        "proof must be a bounded ordinary JSON file",
    )?;
    let mut bytes = Vec::new();
    fs::File::open(path)
        .map_err(|e| e.to_string())?
        .take(limit + 1)
        .read_to_end(&mut bytes)
        .map_err(|e| e.to_string())?;
    require(bytes.len() as u64 <= limit, "oversized proof")?;
    serde_json::from_slice(&bytes).map_err(|e| format!("{}: {e}", path.display()))
}
fn check_run(path: &Path, id: u64, workflow: &str, context: &Context<'_>) -> Result<Run, String> {
    let run: Run = read_json(path)?;
    require(
        run.id == id && id > 0 && run.run_attempt > 0,
        "proof run identity mismatch",
    )?;
    require(
        run.status == "completed" && run.conclusion.as_deref() == Some("success"),
        "required workflow has not completed successfully",
    )?;
    require(
        run.head_sha == context.source && run.head_branch == "main",
        "workflow source/branch is not the accepted main revision",
    )?;
    require(run.path == workflow, "unexpected qualification workflow")?;
    require(
        matches!(run.event.as_str(), "push" | "workflow_dispatch"),
        "qualification cannot use a pull-request/fork/scheduled run",
    )?;
    require(
        run.repository.full_name == context.repository,
        "workflow repository mismatch",
    )?;
    require(
        run.repository.owner.login == context.actor,
        "only the repository owner may authorize pending user platform testing",
    )?;
    Ok(run)
}
fn check(
    manifest: &AcceptanceManifest,
    authorization: &Authorization,
    context: &Context<'_>,
) -> Result<(), String> {
    let a = authorization;
    require(
        a.schema_version == 2
            && (a.policy == POLICY
                || (a.policy == ONE_PLATFORM && context.version.starts_with("3."))
                || is_v210_exception(a, context)),
        "unsupported release qualification policy",
    )?;
    require(
        a.version == context.version && manifest.version == context.version,
        "decision version mismatch",
    )?;
    require(
        manifest.accepted_rc.as_deref() == Some(a.accepted_rc.as_str()),
        "decision RC mismatch",
    )?;
    require(
        a.source_commit == context.source && manifest.source_commit == context.source,
        "decision source mismatch",
    )?;
    require(
        manifest.build_manifest_sha256.as_deref() == Some(a.build_manifest_sha256.as_str()),
        "decision build manifest binding mismatch",
    )?;
    require(
        a.repository == context.repository
            && a.approved_by == context.actor
            && !context.actor.is_empty(),
        "decision owner/repository mismatch",
    )?;
    require(
        provenance::utc_timestamp(&a.approved_at),
        "decision needs a valid UTC approval time",
    )?;
    require(
        !a.rationale.trim().is_empty()
            && !a.limitations.is_empty()
            && a.limitations.iter().all(|s| !s.trim().is_empty()),
        "explicit rationale and disclosed limitations are required",
    )?;
    if is_v210_exception(a, context) {
        require(
            manifest.platforms.iter().any(|entry| {
                entry.platform == "linux"
                    && entry.checks.get("flow_sentence_input") == Some(&CheckState::Fail)
                    && entry
                        .evidence
                        .as_deref()
                        .is_some_and(|s| !s.trim().is_empty())
            }),
            "the reproduced Linux GTK3 failure must stay visible in the v2.1.0 receipt",
        )?;
    }
    let ci = check_run(
        &context.proofs.join("ci-run.json"),
        a.ci_run,
        ".github/workflows/ci.yml",
        context,
    )?;
    let runtime = check_run(
        &context.proofs.join("runtime-run.json"),
        a.runtime_run,
        ".github/workflows/full-regression.yml",
        context,
    )?;
    check_run(
        &context.proofs.join("package-run.json"),
        a.package_run,
        ".github/workflows/product-packaging.yml",
        context,
    )?;
    require(
        a.ci_run != a.runtime_run && a.runtime_run != a.package_run && a.ci_run != a.package_run,
        "qualification runs must be distinct",
    )?;
    let jobs: Jobs = read_json(&context.proofs.join("ci-jobs.json"))?;
    require(
        jobs.jobs.len() == jobs.total_count,
        "truncated CI job listing",
    )?;
    for name in [
        "Rust workspace",
        "trainer 前端",
        "librime runtime smoke",
        "原生冒烟(ubuntu-latest)",
        "原生冒烟(macos-latest)",
        "原生冒烟(windows-latest)",
    ] {
        let found: Vec<_> = jobs.jobs.iter().filter(|j| j.name == name).collect();
        require(
            found.len() == 1
                && found[0].status == "completed"
                && found[0].conclusion.as_deref() == Some("success")
                && found[0].run_id == ci.id
                && found[0].head_sha == context.source,
            "a mandatory CI job is missing, duplicated, failed, pending or from another revision",
        )?;
    }
    // The workflow must produce this file by rerunning audit_shards.py collect
    // over downloaded input + ALL sixteen logs/receipts, not by trusting a table.
    let coverage: Coverage = read_json(&context.proofs.join("coverage.json"))?;
    let joint = super::joint_release(context.version);
    let version = if joint { 2 } else { 1 };
    require(
        coverage.version == version
            && coverage.revision == context.source
            && coverage.run == format!("{}.{}", runtime.id, runtime.run_attempt),
        "full-audit receipt provenance mismatch",
    )?;
    require(
        coverage.partitions_completed == 16
            && provenance::is_hex(&coverage.plan_sha256, 64)
            && coverage.rows.static_rows > 0
            && coverage.rows.extended > 0
            && coverage.rows.open >= 1000,
        "complete native audit coverage is required",
    )?;
    if joint {
        let measured = coverage.joint.ok_or("missing joint coverage")?;
        let ranks = std::fs::read(context.proofs.join("rank-changes.tsv"))
            .map_err(|_| "missing rank diff")?;
        let review = std::str::from_utf8(&ranks).map_err(|_| "malformed rank diff")?;
        let mut lines = review.lines();
        require(
            coverage.rows.static_rows == 141138
                && coverage.rows.extended == 1301434
                && coverage.rows.open == 1000
                && measured.mappings == 197719
                && measured.protected == 2959
                && measured.changed.selected == 0
                && measured.rank_changes_sha256 == provenance::digest(&ranks)
                && lines.next() == Some("phase\tcode\ttext\tlegacy_rank\tjoint_rank")
                && lines.clone().filter(|s| s.starts_with("clean\t")).count() as u64
                    == measured.changed.clean
                && lines.clone().filter(|s| s.starts_with("learned\t")).count() as u64
                    == measured.changed.learned
                && lines.all(|s| s.starts_with("clean\t") || s.starts_with("learned\t")),
            "incomplete joint coverage or unbound rank changes",
        )?;
    }
    Ok(())
}

/// Verify platform acceptance, external run evidence and the current version's actual bytes.
/// Returns all failures; callers must never publish unless this is empty.
pub fn verify(
    manifest: &AcceptanceManifest,
    authorization: &Authorization,
    context: &Context<'_>,
) -> Vec<Violation> {
    let decision = check(manifest, authorization, context);
    let v210 = decision.is_ok() && is_v210_exception(authorization, context);
    let mut violations = if decision.is_ok() && authorization.policy == ONE_PLATFORM {
        super::check_stable(manifest, context.version)
    } else {
        check_stable_with_platform_policy(manifest, context.version, |platform, check, state| {
            v210 && v210_defers(platform, check, state)
        })
    };
    if let Err(message) = decision {
        violations.push(Violation {
            platform: None,
            check: None,
            message,
        });
    }
    provenance::verify_with_checks(manifest, context.source, context.artifacts, violations)
}

// Synthetic tests exercise release authorization logic, not platform acceptance.
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn v210_defers_only_missing_receipts_and_the_disclosed_linux_failure() {
        assert!(v210_defers(
            "windows",
            "clean_install",
            CheckState::Unverified
        ));
        assert!(v210_defers(
            "linux",
            "flow_sentence_input",
            CheckState::Fail
        ));
        assert!(!v210_defers("linux", "clean_install", CheckState::Fail));
        assert!(!v210_defers(
            "windows",
            "flow_sentence_input",
            CheckState::Fail
        ));
        assert!(!v210_defers(
            "android",
            "trainer_lifecycle",
            CheckState::NotApplicable
        ));
    }

    #[test]
    fn exception_matches_only_exact_source_seal_owner_and_run_ids() {
        let mut auth: Authorization = serde_json::from_value(serde_json::json!({
            "schema_version": 2, "policy": V210_POLICY, "version": "2.1.0",
            "accepted_rc": "2.1.0-rc.1", "source_commit": V210_SOURCE,
            "build_manifest_sha256": V210_SEAL, "repository": "jacek4yang/rime-xhup-flow",
            "approved_by": "jacek4yang", "approved_at": "2026-12-12T05:07:46Z",
            "rationale": "SYNTHETIC", "limitations": [V210_KNOWN_LIMITATION],
            "ci_run": 48845830102u64, "runtime_run": 48845790497u64, "package_run": 48856261888u64
        }))
        .unwrap();
        let mut ctx = Context {
            version: "2.1.0",
            source: V210_SOURCE,
            repository: "jacek4yang/rime-xhup-flow",
            actor: "jacek4yang",
            artifacts: Path::new("not-read"),
            proofs: Path::new("not-read"),
        };
        assert!(is_v210_exception(&auth, &ctx));
        ctx.version = "2.1.1";
        assert!(!is_v210_exception(&auth, &ctx));
        ctx.version = "2.1.0";
        ctx.actor = "other";
        assert!(!is_v210_exception(&auth, &ctx));
        ctx.actor = "jacek4yang";
        auth.package_run += 1;
        assert!(!is_v210_exception(&auth, &ctx));
        auth.package_run -= 1;
        auth.build_manifest_sha256 = "f".repeat(64);
        assert!(!is_v210_exception(&auth, &ctx));
    }
}
