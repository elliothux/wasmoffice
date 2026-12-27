# WasmOffice Swift Bindings

Swift Package Manager (`Package.swift` + `CWasmOffice` binary/module wrapper) over `modules/ffi-native/include/wasmoffice.h` (`ABI 19`, SDK version `0.0.5`).

**Status:** Verified on macOS arm64 (`macos-15`) in CI (`swift test`, `WasmOffice.xcframework.zip` packaged and checksum-synced to `elliothux/wasmoffice-swift` tag `0.0.5`).

- Distribution repository: `https://github.com/elliothux/wasmoffice-swift`
- Binary target URL: `https://github.com/elliothux/wasmoffice/releases/download/v0.0.5/WasmOffice.xcframework.zip`
- Checksum verification: matched against `SHA256SUMS.txt` on the corresponding GitHub Release.
