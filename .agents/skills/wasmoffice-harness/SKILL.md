---
name: wasmoffice-harness
description: Prepare a WasmOffice engineering task for another agent, implement an assigned fix or feature through acceptance, or review an existing change. Use for task handoffs, stage work, correctness, performance and architecture changes. Use direct inspection for wording and mechanical edits.
---

# WasmOffice task harness

Read [AGENTS.md](../../../AGENTS.md). Use the requested scope. A handoff delivers an executable assignment, an implementation delivers verified behavior, and a review delivers findings. A request to design or review alone leaves product code intact. Use the linked skill files directly if the host does not expose their names.

## Prepare the assignment

Use the request and owning subplan as the source of truth. Check both working trees for existing changes. For a small fix, carry these facts in context. For work passed between agents, put a compact task in the owning subplan or response. Reuse existing IDs and assertions. See the [handoff example](../../../internal/docs/p58-8f-document-integrity.md#f1-执行任务) and [scope guide](../../../internal/docs/references/testing-scope.md).

| Specify | What the implementer needs |
|---|---|
| Outcome | One user operation, starting input, action, allowed success or explicit refusal, observable endpoint and unchanged neighbors. Identify exclusions and the exact completion scope. |
| Ownership | Authoritative state, affected readers and writers, host boundary, relevant reference and the shortest path from input to result. Leave implementation choices open where the contract permits. |
| Acceptance | Per requirement give a reproducible input or ID, an independent expected value or threshold, a counterexample that must fail for the right reason, required environments and the exact command or inspection. |
| Cost | Name the change size Δ, unrelated size N, a measurable work counter and budget. Name the comparable baseline for hot paths. Explain full work intrinsic to the operation. |
| Handoff | List required checks separately from diagnostic or later-stage work. Include the baseline failure, existing unrelated failures, source revisions and local changes the next agent needs. |

Use [$wasmoffice-stage-tests](../wasmoffice-stage-tests/SKILL.md) to select the required tests. Resolve routine details from the repository. Preserve the assignment across context changes. If a fixture or threshold is wrong, establish the independent reason and report the change in coverage explicitly.

## Implement against the contract

1. Trace the real caller through the authoritative model to the requested endpoint. Reproduce on the starting build. For a feature, establish an independently checkable example. For a refactor, capture behavior and cost before editing.
2. Fix the shared cause at its owner. Complete one observable path, including invalidation, failure and cleanup where applicable. Rebuild the affected products before testing their public entry points. Run the narrow checks as you work.
3. For hot paths, hold Δ fixed and grow unrelated input. Compare visits, expensive allocations, copies and bytes before optimizing timings. Account separately for affected dependents and mandatory output. Apply the owning plan's noise and resource rules.

## Review the result from the user's side

Re-read the assignment and the actual diff, including new files and changed tests in both repositories. Put aside the implementation explanation.

- Apply [$simplify](../simplify/SKILL.md). Trace what would break if the largest new mechanism disappeared. Remove needless state and work. State the invariant or measurement that justifies any material complexity retained.
- Apply [$anti-cheating](../anti-cheating/SKILL.md). Try to falsify the result on a variation outside the original example. For changed behavior, verify that the checker detects a plausible wrong result. For review-only work keep experiments isolated.
- Address in-scope findings, rerun the affected checks and repeat the affected review until the evidence supports the scope or a concrete blocker remains. Rebuild after the last source change. Preserve unrelated edits.

## Decide what can be handed over

Run the complete assigned checks on the final candidate. Follow the stage skill for formal acceptance. A task can pass with an unrelated parent-stage gap only when the frozen task scope excludes it and the gap has been verified and disclosed.

Lead with the result and exact scope. Give the evidence per requirement, the most important counterexample tried, any design trade-off or simplification, measured costs and remaining gaps. Include commands or report locations that another agent can replay. Distinguish failed behavior from unexecuted or stale evidence. Describe self-review as self-review. For a blocked task give the smallest remaining action and preserve the failing input.
