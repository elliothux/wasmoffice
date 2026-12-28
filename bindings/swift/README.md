# WasmOffice Swift Bindings

Swift Package Manager (`Package.swift` + `CWasmOffice` binary/module wrapper) over `modules/ffi-native/include/wasmoffice.h` (`ABI 20`, SDK version `0.0.6`).

**Status:** Verified on macOS arm64 (`macos-15`) in CI (`swift test`, `WasmOffice.xcframework.zip` packaged and checksum-synced to `elliothux/wasmoffice-swift` tag `0.0.6`).

- Primary SwiftPM URL: `https://wasmoffice.dev/wasmoffice.git` (HTTP `307` redirect to `https://github.com/elliothux/wasmoffice-swift.git`, active after deploying `apps/website` on `release`)
- Upstream GitHub mirror: `https://github.com/elliothux/wasmoffice-swift.git`
- Binary target URL: `https://github.com/elliothux/wasmoffice/releases/download/v0.0.6/WasmOffice.xcframework.zip`
- Checksum verification: matched against `SHA256SUMS.txt` on the corresponding GitHub Release.
