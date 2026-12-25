# @wasmoffice/agent-mcp

Local stdio MCP server, CLI (`wasmoffice-agent`), workspace guard, skill loader, and Node.js document/deck runtime adapter for WasmOffice.

## Highlights

- **Single shared tool catalog**: Reuses `@wasmoffice/agent-core` authorization, schema validation, citation checks, and error codes across both CLI and stdio MCP transports.
- **Local-first execution**: Runs document inspection, editing, auditing, and deck workflows locally through `@wasmoffice/node` with explicit workspace root and write/screenshot gates.
- **Deterministic replay**: Supports recording and offline replay transports without default network requests or paid model calls.

## Documentation

- [WasmOffice Documentation](https://wasmoffice.dev/)
- [Source Repository](https://github.com/elliothux/wasmoffice)
