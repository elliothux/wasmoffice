# wasmoffice-sys

Low-level Rust FFI bindings for the WasmOffice native C ABI (ABI 20).

By default, `build.rs` searches:
1. `WASMOFFICE_NATIVE_LIB_DIR` (directory containing `libwasmoffice_native.a` on Unix or `wasmoffice_native.lib` on Windows).
2. Local workspace build output (`modules/ffi-native/_build/native/release`).
3. Prebuilt release archive from GitHub Releases verified with SHA-256.

On `x86_64-pc-windows-msvc`, `wasmoffice_native.lib` uses the static MSVC CRT (`/MT`). Enable `-C target-feature=+crt-static` (configured in the workspace root `.cargo/config.toml`) to match CRTs and avoid `LNK4098` crashes.
