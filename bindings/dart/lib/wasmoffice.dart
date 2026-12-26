/// Thin Dart FFI SDK bindings for the wasmoffice native C ABI (ABI 19, SDK 0.0.4).
library wasmoffice;

export 'src/engine.dart' show WasmofficeEngine, WasmofficeSession;
export 'src/native_abi.dart'
    show
        WasmofficeException,
        WasmofficeFormat,
        kExpectedAbiVersion,
        kExpectedSdkVersion,
        kInputByteBudget;
