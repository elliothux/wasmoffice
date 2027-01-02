---
name: simplify
description: Review WasmOffice implementation changes for unnecessary state, indirection, dependencies and work. Use during implementation self-review, refactoring and code review, including MoonBit, Rust, TypeScript and test infrastructure.
---

# Simplify

Follow [AGENTS.md](../../../AGENTS.md). Work within the assigned change. For review-only requests, report the findings. During implementation, simplify where the change preserves the required behavior, resource budgets and failure handling.

## Follow one operation

Start with a real caller and trace the data through the result. Read the producers, consumers, replaced path and affected tests. Check staged, unstaged and new files. Inspect the private checkout separately for affected tests. Use [P58.0D](../../../internal/docs/p58-0d-module-design.md) and the [SDK contract](../../../internal/docs/references/sdk.md) for ownership.

- MoonBit format modules own semantics. Shared kernel code enforces common invariants. View code projects document results. Rust raster code consumes scene data. TypeScript and native hosts own their platform behavior.
- Keep necessary ABI, permission, revision, cancellation, ordering, lifetime and ownership checks. Seek a single conversion at each real boundary and one writable source for each fact.

## Test whether complexity earns its place

| Inspect | Decision |
|---|---|
| Wrapper, factory, interface, option or generic framework | Name the distinct contract, reuse or policy it carries. Inline pure pass-throughs when the underlying operation already fits. |
| Secondary index, cache or retained object | Identify its owner, invalidation inputs, reclamation point and measured work saved. Check undo, branch changes and close when relevant. Compare a direct implementation. |
| Local edit or viewport movement | Count touched data, conversions, allocations and transferred bytes. Trace whole-document walks, sorts, clones and re-encoding to an actual need. Keep work proportional to affected dependencies. |
| New special branch or dependency | Tie it to a documented format rule, platform requirement or measured benefit. Consolidate repeated rules at the owner. Include package size and loading effects. |
| Old and new paths, generated files, test helpers | Update callers and delete superseded code in scope. Regenerate derived artifacts. Reuse setup while preserving the independent oracle and failure diagnostics. |

Retain useful abstractions when they protect a real invariant or improve clarity. Line count and number of helpers alone do not settle the decision. Check the revised diff for orphaned callers, stale exports, debug output and speculative knobs. Rerun affected checks, including cost measurements when the path changed. Report substantive removals or the trade-off behind retained complexity.
