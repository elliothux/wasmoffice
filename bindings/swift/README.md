# wasmoffice Swift Bindings (UNVERIFIED on Linux)

Swift Package Manager (`Package.swift` + `CWasmoffice` module map) wrapper over `modules/ffi-native/include/wasmoffice.h` (`ABI 19`, SDK version `0.0.4`).

**Status:** Unverified in this environment because the Swift toolchain (`swift`) is not installed on Linux x86_64. macOS/iOS static library linking, `swift build`, and `swift test` remain pending verification on a host with Swift installed.

Note: Check `wasmoffice_format_t` C enum signedness (`UInt32` vs `Int32`) against Clang importer output on macOS/Linux when verifying with `swiftc`.
