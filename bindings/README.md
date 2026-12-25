# wasmoffice Language Bindings

All bindings wrap the stable C ABI in `modules/ffi-native/include/wasmoffice.h` (`ABI 19`, SDK version `0.0.3`) and fail immediately on missing native libraries, ABI mismatches, or SDK version mismatches. Business logic and format protection remain exclusively in MoonBit.

## Support and Verification Matrix

| Language | Path | OS / Arch | Toolchain | ABI Check | Verified Operations | Unverified Capabilities |
|---|---|---|---|---|---|---|
| Rust | `native/crates/wasmoffice-host` | Linux x86_64 | `rustc 1.100.0` / `cargo 1.100.0` | `SDK_PROTOCOL_ABI = 19` | Source wired (`Format::Importer`, `pub mod protocol`, `execute_typed`, `import_external_bytes`, exhaustive CLI matches) | `cargo test` blocked: `libwasmoffice_native.a` pending + no local Cargo registry cache (`crates.io` offline) |
| Python | `bindings/python` | Linux x86_64 | `Python 3.12.16`, `pytest 9.2.0`, `mypy`, `poetry-core 2.5.0` | `ABI == 19`, `SDK == "0.0.3"` | `py_compile`, `mypy --strict` (6/6 files, 0 issues), offline wheel `wasmoffice-0.0.3-py3-none-any.whl`, `pytest` 4/4 non-native tests (64-bit range parse, missing lib & ABI mismatch stub, atomic save preservation, negative `mypy` mismatch rejection) | 2 live `libwasmoffice_native.so` pytest tests + `examples/headless_workflow.py` pending `.so` build |
| Go | `bindings/go` | Linux x86_64 | `go 1.24.3` (cgo) | `ABI == 19`, `SDK == "0.0.3"` | Source + `runtime.Pinner` + generic `Execute[T]` + test suite written | `go test` pending `libwasmoffice_native.a`; cross-OS builds (macOS/Windows) and packaging |
| Java | `bindings/java` | Linux x86_64 | `OpenJDK 21.0.13` (FFM `--enable-preview`) | `ABI == 19`, `SDK == "0.0.3"` | `javac --release 21 --enable-preview` compiled cleanly (library + smoke test) | Runtime smoke test pending `libwasmoffice_native.so`; non-preview JDK 22+, Maven/Gradle packaging, macOS/Windows |
| .NET | `bindings/dotnet` | Linux x86_64 | `.NET SDK 10.0.115` | `ABI == 19`, `SDK == "0.0.3"` | `dotnet build` succeeded (0 warnings, 0 errors, offline, zero NuGet deps) | Runtime smoke test pending `libwasmoffice_native.so`; NuGet packaging, Windows/macOS runtimes |
| Dart | `bindings/dart` | Linux x86_64 | `Dart SDK 3.14.0` (`dart:ffi`) | `ABI == 19`, `SDK == "0.0.3"` | `dart analyze` clean (`No issues found!`), consumed directly by `examples/client-adapters/flutter-host/` (`dart pub get` + `dart test` non-native cases passed) | Runtime smoke test pending `libwasmoffice_native.so`; Android/iOS/macOS/Windows runtime, pub.dev packaging |
| Swift | `bindings/swift` | Pending | Not installed on Linux | `ABI == 19`, `SDK == "0.0.3"` | Source + SPM `Package.swift` + `CWasmoffice` module map only | **Unverified**: Swift toolchain absent; requires macOS/iOS or Linux Swift verification |
