# @wasmoffice/collaboration-server

Embeddable Node.js real-time collaboration server SDK, WebSocket transport, storage adapters, and CLI for WasmOffice.

[Website](https://wasmoffice.dev/) · [SDK Docs](https://wasmoffice.dev/en/docs/sdks/) · [GitHub](https://github.com/elliothux/wasmoffice)

## Requirements

- Node.js `>=26.0.0` (ESM)

## Key Exports

| Subpath                                      | Description                                 |
| -------------------------------------------- | ------------------------------------------- |
| `@wasmoffice/collaboration-server`           | Collaboration server SDK barrel export      |
| `@wasmoffice/collaboration-server/protocol`  | WOCB v1 binary frame codec helpers          |
| `@wasmoffice/collaboration-server/storage`   | Storage adapter interfaces (SQLite, PG, S3) |
| `@wasmoffice/collaboration-server/ws-server` | WebSocket collaboration server handler      |
| `@wasmoffice/collaboration-server/config`    | Server configuration loading and checks     |
| `@wasmoffice/collaboration-server/cli`       | `wasmoffice-collaboration` CLI entrypoint   |

## License

[Apache-2.0](https://github.com/elliothux/wasmoffice/blob/main/LICENSE)
