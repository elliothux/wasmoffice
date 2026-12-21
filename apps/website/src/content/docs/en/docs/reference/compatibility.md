---
title: Compatibility & Limits
description: Browser engine requirements, runtime support matrix, per-format size budgets, and explicit boundaries.
---

## Runtime Support

| Host Environment | Status | Notes |
| --- | --- | --- |
| Chrome / Chromium (WasmGC + OffscreenCanvas) | **Supported** | Primary tested browser engine |
| Node.js 26 (ESM) | **Supported** | Shares the exact WasmGC engine with browsers |
| Other browser engines (Safari / Firefox) | Out of scope | Not currently maintained or tested |
| Standalone native CLI | Planned (P33) | Not yet released |
| Go / Rust / Python / Swift bindings | Planned (P40) | Built on the same MoonBit core + native C ABI |

## Build & Protocol Constraints

- **Per-format Wasm budget**: Each `<format>.wasm` optimized with `moon-wasm-opt -Oz` is hard-capped at `16 MiB` (16,777,216 B).
- **Protocol surface**: 418 operations (355 public + 63 internal), all `typedRequest: true`.
- **ABI version**: Currently **ABI 19** (`js-string` plus 64 KiB linear memory scratchpad chunking).
- **Localization**: Default editor UI ships `zh-CN` and `en-US`; the website and examples support five locales (`en`, `zh`, `ja`, `ko`, `es`), and docs support `en` and `zh` (other locales fall back to `en`).

## Explicitly Out of Scope (Current)

- VBA macro execution and legacy binary formats (`.doc` / `.xls` / `.ppt`).
- OCR (P30), PDF certificate verification/signing (P31), review-based AI editing (P29), and real-time multi-user sync (P32 / P42).
