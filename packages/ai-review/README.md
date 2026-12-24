# @wasmoffice/ai-review

Decoupled ecosystem plugin for deterministic local auditing, privacy redaction, and reviewable AI edit workflows on top of WasmOffice SDK public plugin APIs.

## Highlights

- **Zero core coupling**: Depends only on public exports from `@wasmoffice/wasm`, `@wasmoffice/web-core`, and `@wasmoffice/ui`. Contains no LLM SDKs, API keys, endpoints, or default network calls.
- **Offline local audit**: Works without any `AiTransport` provider using MoonBit deterministic outline, scope read, and audit operations.
- **Privacy & policy gateway**: Separates `readScope`, `writeScope`, `allowedTools`, and `egress`; replaces hidden and formula-tainted content with unforgeable per-session placeholders; disables media output when hidden or unsafe; rejects forged placeholders and out-of-scope suggestions atomically.
- **Reviewable edits & real receipts**: Previews changes in an isolated candidate (with explicit revision author on DOCX), shows P35 diffs before approval, requires explicit confirmation matching `(documentId, revision, selectionGeneration, candidateId)`, commits in one undoable batch, and distinguishes `suggested`, `modified` (unsaved), and `saved` (persisted) states.

## Documentation

- [WasmOffice Documentation](https://wasmoffice.dev/)
- [Source Repository](https://github.com/elliothux/wasmoffice)
