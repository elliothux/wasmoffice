---
name: anti-cheating
description: Audit wasmoffice changes for fixture-specific production branches, circular expectations, and hidden test failures. Use when designing acceptance, reviewing changed behavior and evidence, or checking test and benchmark integrity before delivery.
---

# Anti-Cheating Audit

Use the root [AGENTS.md](../../../AGENTS.md) for execution policy. For implementation work, repair in-scope issues and verify the corrected path. For review-only work, report findings. Product behavior follows document inputs and format contracts. Test expectations need an independent basis.

## Review scope

For delivery, examine the assigned change against its starting state, including changes to tests, evidence, filters and the runner. For an explicit audit honor the requested file, diff, or commit range. For a repository-wide audit without a specified range, inspect staged, unstaged, and untracked changes in the parent repository and available private `internal/` checkout. Include unpushed commits relative to each repository's configured upstream merge base. State the bases used; if one is unavailable, review the available scope and report the history limitation. Read related callers only as needed to resolve a candidate.

Private tests and fixtures live in `internal/test-lab/`. Inspect `internal/`'s own Git diff as well as the parent's gitlink. If the private checkout is unavailable, identify the missing test evidence and continue the production review.

## Find and evaluate candidates

1. Trace changed production branches to their input fields and format rules. Cross-search distinctive sample names, hashes, expected strings, and numeric values from related tests.
2. Inspect changed expectations, snapshots, thresholds, case selection, and pass/fail reporting. Establish whether each change follows an independent contract or reference result.
3. Classify matches with [patterns.md](patterns.md). A literal match alone is not a finding.

For each candidate, ask:

- Would this behavior still belong if the fixture or test were removed?
- Does it generalize to other documents with the same format properties?
- Does the expectation come from a contract or independent reference, rather than copying the result under test?
- Could the runner report success while skipping the intended case or hiding its failure?

Use ONLYOFFICE core/sdkjs first and LibreOffice second when establishing reference behavior, honoring explicit user decisions. Reuse existing evidence; an audit does not require compiling reference repositories or running a full suite.

## Challenge the evidence

- Vary a non-semantic detail such as text, part order or an unrelated row. Then change one meaningful input with a predictable result. Check the intended data path, including the actual host, backend, font or resource when relevant.
- Exercise the same oracle on a valid output and one plausible defect. It should reject the mutant for the selected field. Check refusal codes and unchanged state when refusal is the specified result.
- Compare required IDs, environments and endpoints with actual leaves. Follow skipped cases, exceptions, timeouts and stale builds through the exit code and final verdict. A file path, digest or aggregate proves only its own property.
- For a speed claim, compare the actual delivered content and timing boundaries. Check warmup, samples, allocation, transfer and deferred work. Keep a reduced workload or missing output out of the speed comparison.

Use the applicable checks. Preserve the original expected result when fixing the implementation. When a reference is wrong, document independent evidence, the old and new expectation, and the effect on coverage.

## Report

Lead with findings and reviewed scope. For each finding, give `path:line`, the production or reporting effect, the matching case or contract, and the smallest shared fix. Distinguish proven coupling from an unresolved suspicion. If none remain, say no findings were identified in the reviewed scope and name missing evidence.

When fixes are requested, implement the input-driven format rule or restore independent expectations and visible failures. Keep fixture-specific setup and fault injection in private tests.
