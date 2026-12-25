# @wasmoffice/agent-core

Zero-DOM tool catalog, skill registry, streaming OpenAI-compatible transport, deck planning/audit engine, and receipt-verified orchestrator for WasmOffice SDK.

## Highlights

- **Shared authorization-aware tool catalog**: Strict JSON-Schema subset validation, compact vs. full projections, policy filtering by capability/format/document/workspace, timeout and byte budgets, citation verification, and untrusted document boundary wrapping.
- **Approved skill registry**: Parses `SKILL.md` frontmatter, rejects duplicate names or IDs, loads only approved skills lazily, and orders active guidance by ascending `routeRank`.
- **Portable transport layer**: Includes provider presets (`deepseek`, `openai`, `custom`), an HTTP SSE/JSON OpenAI-compatible client with secret redaction, a recording wrapper, and a deterministic offline replay transport.
- **Receipt-verified orchestrator**: Separates host instructions from untrusted document excerpts, deduplicates tool call IDs and receipts, keeps settings and memory inspectable and revocable, and verifies edit/save claims strictly against committed receipts.
- **Pure deck planner**: Accessible via `@wasmoffice/agent-core/deck` for slide schema checks, layout audits, missing-page rejection, and single-slide replacement.

## Documentation

- [WasmOffice Documentation](https://wasmoffice.dev/)
- [Source Repository](https://github.com/elliothux/wasmoffice)
