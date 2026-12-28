/// Thin Dart FFI SDK bindings for the wasmoffice native C ABI (ABI 20, SDK 0.0.6).
library wasmoffice;

export 'src/engine.dart' show WasmOfficeEngine, WasmOfficeSession;
export 'src/native_abi.dart'
    show
        WasmOfficeException,
        WasmOfficeFormat,
        kExpectedAbiVersion,
        kExpectedSdkVersion,
        kInputByteBudget;
