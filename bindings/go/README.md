# wasmoffice Go Bindings

Thin cgo wrapper over `modules/ffi-native/include/wasmoffice.h` (`ABI 19`, SDK version `0.0.4`).

- Enforces `wasmoffice_abi_version() == 19` and `wasmoffice_sdk_version() == "0.0.4"` during `Init()`.
- Pairs JSON requests with typed response structs using generic `Execute[T any]`.
- Uses `runtime.Pinner` for Go attachment slices during synchronous cgo calls and always releases `wasmoffice_owned_bytes_t` via `wasmoffice_bytes_free`.
- Requires explicit `Close()` (safe and idempotent to call multiple times).

## Run tests

```bash
go test -v ./...
```
