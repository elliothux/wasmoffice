## 0.0.6

- Updated expected ABI version to `20` for P55 on-demand font system support.
- Synced SDK version to `0.0.6`.

## 0.0.5

- Unified PascalCase naming to `WasmOffice`.
- Enabled `pub.dev` publishing with Dart Native Assets build hook (`hook/build.dart`) downloading and SHA-256 verifying prebuilt `libwasmoffice_native` binaries for `linux-x64`, `linux-arm64`, `darwin-arm64`, and `windows-x64`.
- Updated `WasmOfficeEngine.open()` to resolve bundled Native Assets and system libraries automatically.
