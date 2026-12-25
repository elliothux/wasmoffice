# @wasmoffice/dsh-wasmoffice

Decoupled DSH plugin adapter bridging WasmOffice tool catalogs, delayed-disclosure skill routing, and reviewable approvals.

## Highlights

- **Shared agent core**: Delegates tool schemas, policy enforcement, skill frontmatter parsing, and receipt verification to `@wasmoffice/agent-core`.
- **Delayed-disclosure routing**: Registers approved skills ordered by ascending `routeRank` and loads full skill bodies only when requested.
- **Cordis bundle metadata**: Ships `cordis.patch.yml` alongside compiled ESM outputs and type declarations for DSH host integration.

## Documentation

- [WasmOffice Documentation](https://wasmoffice.dev/)
- [Source Repository](https://github.com/elliothux/wasmoffice)
