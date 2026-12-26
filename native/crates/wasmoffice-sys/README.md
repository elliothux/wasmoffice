# wasmoffice-sys

Low-level Rust FFI bindings for the WasmOffice native C ABI (ABI 19).

By default, `build.rs` searches:
1. `WASMOFFICE_NATIVE_LIB_DIR` (directory containing `libwasmoffice_native.a` on Unix or `wasmoffice_native.lib` on Windows).
2. Local workspace build output (`modules/ffi-native/_build/native/release`).
3. Prebuilt release archive from GitHub Releases verified with SHA-256.
