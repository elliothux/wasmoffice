---
title: Engine Loading & Recovery
description: loadEngine compilation caching, HTTP Range 206 streaming opens, IndexedDB confirmation logs, and error diagnostics.
---

## Shared Loading & Caching

`loadEngine(source, signal?)` accepts `{ url, build }`, a `Uint8Array`, or a precompiled `WebAssembly.Module`. Matching URL and build identities share fetch and compilation results (up to 4 cached engine sources). Active editors each own an exclusive Worker; closed idle Workers stay warm for up to 15 seconds for same-build reuse.

## Worker Loss & Cross-Session Recovery

All four React editors maintain a confirmation log in same-origin IndexedDB by default:

- Pass `recovery: { key, maxTransactions, maxBytes }` to specify a stable document key and tighter limits (defaults: 16,384 replay transactions, 4 GiB payload).
- Pass `recovery: false` for memory-only recovery (recommended for embedded demos).
- When collaborating, confirmed recovery-journal entries attach optional `txId` and `collaborationGeneration` metadata so offline replay never duplicates committed transactions.
- If a Worker crashes, users can click **Recover Editing** to replay the original file plus the confirmation log; if verification fails, the latest validated `-recovery` copy remains downloadable.

## Failure Stages & Error Objects

On load or open failure, `DocumentError` reports:

- `stage`: `engine` (Wasm compile), `worker` (spawn/boot), `font` (font load/register), etc.
- `code`, `part`, `offset`, `resource`, and the original `cause`.
- Atomically rejected edits never corrupt revision history or trigger crash recovery.
