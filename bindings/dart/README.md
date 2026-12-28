# wasmoffice Dart FFI Bindings

Zero-dependency `dart:ffi` wrapper over `libwasmoffice_native.{so,dylib,dll}` (`ABI 20`, SDK version `0.0.6`), designed for consumption by `examples/client-adapters/flutter-host/`.

- `WasmOfficeEngine`: loads library, enforces `ABI == 20` and `SDK == "0.0.6"`.
- `WasmOfficeSession`: implements `Finalizable` with `NativeFinalizer` safety net and explicit idempotent `dispose()`.
- Provides `openBytes`, `callJson`, `takeOutput`, `addFont`, and `dispose`.

## Analyze & run smoke test

```bash
dart analyze
WASMOFFICE_NATIVE_LIB=/path/to/libwasmoffice_native.so dart run test/wasmoffice_smoke.dart
```
