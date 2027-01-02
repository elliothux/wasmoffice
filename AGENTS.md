# AGENTS — wasmoffice

## Goal

- Build a cross-platform, self-contained, high-performance Office engine and embeddable SDK for documents (DOCX), spreadsheets (XLSX), presentations (PPTX), and PDF across Web browsers, Node.js/edge runtimes, native CLI, desktop hosts, and multi-language bindings. Run the engine in process with **zero external runtime dependencies**. Curated in-process libraries are allowed. The target and boundaries belong in the [SDK contract](internal/docs/references/sdk.md).
- The project has **zero users**. Deliver usable features first. Reference milestones include [P54](internal/docs/implemented/p54-full-platform-distribution.md), [P55](internal/docs/p55-font-system.md), and [R4](internal/docs/r4-cross-browser-and-tiered-testing.md) alongside [P14](internal/docs/implemented/p14-compatibility-performance.md), [C0](internal/docs/implemented/c0-real-file-compatibility.md), [R2](internal/docs/implemented/r2-architecture-and-performance.md), and [G4](internal/docs/implemented/g4-office-sdk-productization.md).
- Give [P58](internal/docs/p58-day-one-architecture-and-vello.md) the highest execution priority until its required stages pass acceptance. Defer all other plans. Follow the [roadmap](internal/docs/references/roadmap.md#当前执行顺序) for sequencing.
- Design from Day One around the required user operations. Start P58.1 from the minimal workspace verified in [P58.0E](internal/docs/p58-0e-clean-workspace.md). Consult the isolated baseline for specific algorithms, fidelity checks, and cost comparisons. Change the lowest affected layer directly. Update callers, tests, and docs, and remove superseded implementations.
- Scale compute, memory allocation, boundary transfer, and I/O with the affected change size rather than total document size. Eliminate redundant work before micro-optimizing it.
- Limit compatibility work to document formats. Keep one current implementation for each operation.
- Build the smallest complete feature. Reuse independently verified code that fits the target boundaries. Add structure for a demonstrated gap. Feature priorities are P0 for core functionality, P1 for broader compatibility and performance, and P2 for secondary integrations such as AI, collaboration, and diff. These priorities are separate from phase IDs and execution order.
- Preserve document integrity, recovery, security, accessibility, and resource limits in every priority. During P0 feature work, address performance when a hang, unusable interaction, or resource failure blocks the feature.

## Execution

- Complete requested changes using the conversation and existing results. Reuse authorization already given. Ask only for missing decisions or new authority.
- Follow explicit user instructions over skill guidance. Read directory-specific instructions. If a skill would halt authorized work, link its file and quote the instruction.
- Prepare a reviewable result first. Obtain user authorization before external writes, commits, pushes, publication, deployment, destructive cleanup, or changes to credentials or permissions.
- Work in this repository. Preserve unrelated edits, user data, reference checkouts, and compact failure evidence. Expand scope only with user authorization.
- Use `dev` in both repositories for P58 implementation and `main` for the stable line. Follow the [integration plan](internal/docs/p58-9-integration.md) for the final PR. For authorized pushes, push the private commit before updating the parent gitlink. Other branches and history rewrites require an explicit user request.
- Local bounded Docker work and reference clones under `references/` are authorized. Keep private inputs local and preserve unrelated resources.
- Handle routine work directly. Use subagents only for explicitly requested parallel work. After a context reset, resume the current goal.
- After two attempts without new evidence, reassess the blocker and choose another approach.

## Communication

These rules summarize dualface/ste-zh for user-facing replies.

- Answer first, then give necessary evidence and limitations. Describe results rather than each tool call.
- Use familiar words, concrete verbs, and active voice. Keep one fact or action per sentence. Put conditions before actions.
- Use one name per concept. Explain unfamiliar terms once. Preserve identifiers, commands, paths, and quoted output exactly.
- Separate completed work from verified behavior. Give the check method, result, and scope. Distinguish failure, unexecuted checks, and missing evidence.
- Label hypotheses and unknown facts. State how to resolve uncertainty.
- Use short paragraphs for ordinary answers. Use lists for parallel facts and numbered steps for procedures. Offer choices only for an actual user decision.
- State the intended action and outcome directly. Mention exceptions only when they affect a decision. For Chinese, aim for 30 characters per step and 40 per descriptive sentence.
- Converse in Chinese. Keep code, comments, API docs, commits, GitHub text, root `README.md`, and `AGENTS.md` in English. Preserve other documents' language.

## Implementation

- Keep one authoritative MoonBit implementation of document semantics, atomic transactions, logical resources, calculation, layout, and format codecs. Treat XML, ZIP, and PDF bytes as format I/O boundaries. Enforce document integrity, permissions, and resource limits in the engine across all entry points.
- Keep platform policy and workarounds in the owning SDK, renderer, or host. Supply explicit inputs for I/O, fonts, and environment-dependent operations. Hosts own storage and recovery, scheduling, device resources, UI, and external effects. Share a mechanism only when a concrete cross-host requirement needs it. Follow the [SDK contract](internal/docs/references/sdk.md).
- Keep the shared kernel limited to common invariants. Keep format rules in their domains. Load layout, rendering, conversion, and specialized features only for operations that need them. Choose package boundaries from measured dependencies and costs. Verify single-format editing, saving, and reopening using only in-memory inputs. Gate host-specific capabilities where they ship.
- Handle unknown format extensions by safety tier: preserve independent data losslessly, relocate anchored data across edits, isolate unmigrated constructs as local read-only, and reject operations only when document integrity, signatures, or encryption require it.
- Use `WasmOffice` and `wasmoffice` for first-party identifiers, URIs, and binary protocols. Follow the format specification for standard names.
- Keep TypeScript strict. Resolve type errors with precise types, narrowing, and runtime validation. Keep compiler checks active and code free of `any`, suppression directives, and double assertions.
- Keep hand-written first-party source files within 1000 lines (enforced by check:lines and oxlint; *.generated.* files are excluded). Split by responsibility and export from the owning module.
- Use pinned toolchains and one lockfile per ecosystem. Regenerate generated files with their tools. Commands and module boundaries belong in [development](internal/docs/references/development.md).
- Prefer ONLYOFFICE [core](https://github.com/ONLYOFFICE/core) and [sdkjs](https://github.com/ONLYOFFICE/sdkjs) for Office implementation, layout, algorithms, compatibility behavior, and independent test baselines. Use [LibreOffice](https://github.com/LibreOffice/core) second and [Collabora](https://github.com/CollaboraOnline/online.mirror) for supplementary browser cases; treat other local checkouts under `references/` only as optional UI, API, or fixture research inputs rather than product goals.
- Resolve implementation reference conflicts in that order within the format scope, honoring explicit user choices. Inspect upstream behavior and tests; preserve licenses and source attribution.

## Validation and resources

- Target desktop **Chrome/Chromium**, **Firefox**, and **macOS Safari** (Playwright WebKit plus serial real `/usr/bin/safaridriver` smoke) under the R4 five-layer tiered architecture; Windows/Word and VoiceOver acceptance remain outside scope. Validate P58 units locally on `dev`. Use existing CI for the final PR to `main`. The stable line keeps its push, Smart Nightly, and release checks.
- Proactively use [$wasmoffice-stage-tests](.agents/skills/wasmoffice-stage-tests/SKILL.md) when implementing, fixing, testing, or reviewing WasmOffice behavior, even when the task omits a stage number. Read the skill before coding, choose checks by user operation, and rerun affected checks as you work.
- For P59, inspect the stage plan before implementation and add the matching positive and mutation tests with each feature. Run stage acceptance before declaring a stage complete. Report product failures and missing evidence separately.
- Test user feature flows and observable results. Add checks for changed behavior or concrete integrity, security, recovery, and accessibility risks. Extend existing feature cases where possible.
- Review copy, labels, colors, styling, docs, and mechanical renames directly. Reserve dedicated tests and snapshots for changes to behavior, document fidelity, or accessibility.
- Use focused checks by default. Run the full suite only when focused checks cannot cover a named risk across the affected feature flows. Explain that risk first. Reuse applicable results and deliver once sufficient checks pass.
- Keep expectations independent. Pair internal cross-backend parity with independent external baselines (ONLYOFFICE, LibreOffice, Poppler, `qpdf`) and mutation checks. Apply the same product logic to fixtures and regular files. Preserve assertion strength and report every failure.
- Treat `internal/` (`elliothux/wasmoffice-internal`) as the single private submodule holding internal docs (`internal/docs/`), commercial Enterprise plugins (`internal/enterprise/`), and the verification lab (`internal/test-lab/` with `tests/`, `tools/`, `cases/`, `fixtures/`). Keep public builds independent of `internal/`. Execution details belong in [testing](internal/docs/references/testing.md).
- Keep temporary output in `.temp/<purpose>/`, with one current run and one necessary baseline. Check combined root/private usage before expensive work. Stop new runs at 20 GiB. Clean authorized task-owned output while preserving compact failure evidence. Keep standard build output in its normal location.

## Documentation

- Before writing docs, goals, plans, prompts, or `AGENTS.md`, read https://developers.openai.com/api/docs/guides/latest-model and apply its current best practices.
- Maintain internal docs in `internal/docs/` under its [organization rules](internal/docs/references/README.md). Edit the owning document and link to it elsewhere. Keep proposals to user results, scope, implementation, and sufficient checks.
- Keep root `README.md` to introduction, **WIP** status, documentation links, and license. Move completed plans only after updating indexes and inbound links.
- For docs-only changes, check `git diff --check`, affected links, commands, and status claims. Finish after these checks.

## Updating this file

Read this file in full and follow the guide above. Edit existing rules, merge duplicates, and remove conflicts. Use short, positive instructions. Keep implementation details in their owning docs. Review the diff and run `git diff --check`.
