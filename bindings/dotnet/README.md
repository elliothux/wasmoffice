# wasmoffice .NET Bindings

Thin .NET 10 P/Invoke bindings over `libwasmoffice_native.{so,dylib,dll}` (`ABI 19`, SDK version `0.0.4`).

- Wraps `wasmoffice_context_t *` inside `SafeHandleZeroOrMinusOneIsInvalid` + `IDisposable` `WasmofficeSession`.
- Strictly validates `ABI == 19` and `SDK == "0.0.4"` on `WasmofficeEngine.Load`.
- Zero NuGet dependencies (builds and runs offline).

## Build & run smoke test

```bash
WASMOFFICE_NATIVE_LIB=/path/to/libwasmoffice_native.so \
  dotnet run --project tests/SmokeTest.csproj
```
