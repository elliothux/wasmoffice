# WasmOffice Go Bindings

Thin cgo wrapper over `modules/ffi-native/include/wasmoffice.h` (`ABI 19`, SDK version `0.0.5`).

- Module path: `wasmoffice.dev/sdk` (Go 1.25 4-field `go-import` subdirectory vanity import mapping to `bindings/go`, tagged as `bindings/go/vX.Y.Z`).
- `proxy.golang.org` serves the 4-field `go-import` module transparently to Go 1.21+ consumers; direct VCS fetches (`GOPROXY=direct`) require Go 1.25+.
- Version boundary: published `v0.0.5` remains on `github.com/elliothux/wasmoffice/bindings/go@v0.0.5`. `wasmoffice.dev/sdk` resolves tagged releases starting at `v0.0.6` (or `go get wasmoffice.dev/sdk@main` once the `wasmoffice.dev` Worker deploys from `release`).
- Prerequisite: `pkg-config` must resolve `wasmoffice_native.pc` (built with `modules/ffi-native`).
- Enforces `wasmoffice_abi_version() == 19` and `wasmoffice_sdk_version() == "0.0.5"` during `Init()`.
- Pairs JSON requests with typed response structs using generic `Execute[T any]`.
- Uses `runtime.Pinner` for Go attachment slices during synchronous cgo calls and always releases `wasmoffice_owned_bytes_t` via `wasmoffice_bytes_free`.
- Requires explicit `Close()` (safe and idempotent to call multiple times).

## Run tests

```bash
go test -v ./...
```
