# WasmOffice Language Bindings

All bindings wrap the stable C ABI in `modules/ffi-native/include/wasmoffice.h` (`ABI 19`, SDK version `0.0.5`) and fail immediately on missing native libraries, ABI mismatches, or SDK version mismatches. Business logic and format protection remain exclusively in MoonBit.

## Support and Verification Matrix

| Language | Path | OS / Arch | Toolchain | ABI Check | Verified Operations (Linux x86_64) | Pending CI / Cross-OS |
|---|---|---|---|---|---|---|
| Rust | `native/crates/{wasmoffice,wasmoffice-sys,wasmoffice-raster,wasmoffice-host,wasmoffice-cli}` | Linux x86_64 | `rustc 1.100.0` / `cargo 1.100.0` | `ABI 19`, `0.0.5` | `--locked` release build, `cargo test` (25/25), `wasmoffice version`, `cargo package -p wasmoffice-sys --list` (no static/shared archive), `nfpm` `.deb`/`.rpm` | `linux-arm64`, `darwin-arm64`, `windows-x64` in CI `native-matrix` |
| Python | `bindings/python` | Linux x86_64 | `Python 3.12.16`, `pytest 9.2.0`, `mypy` | `ABI == 19`, `SDK == "0.0.5"` | `sdist` + `manylinux_2_28_x86_64` wheel, isolated venv create/save without `WASMOFFICE_NATIVE_LIB`, `pytest` (6/6), `mypy --strict` (8/8 files) | `linux-arm64`, `darwin-arm64`, `windows-x64` wheels in CI |
| Go | `bindings/go` | Linux x86_64 | `go 1.24.3` (cgo + `pkg-config`) | `ABI == 19`, `SDK == "0.0.5"` | `go test -v ./...` (2/2 via `wasmoffice_native.pc`) | `linux-arm64`, `darwin-arm64` in CI |
| Java | `bindings/java` | Linux x86_64 | `Temurin OpenJDK 25` (`--release 22` official FFM) | `ABI == 19`, `SDK == "0.0.5"` | `mvn test package`, `linux-x86_64` classifier JAR, isolated `java --enable-native-access=ALL-UNNAMED` auto-load without `WASMOFFICE_NATIVE_LIB` | `linux-aarch64`, `osx-aarch64`, `windows-x86_64` classifiers in CI |
| .NET | `bindings/dotnet` | Linux x86_64 | `.NET SDK 10.0.115` (`net8.0`) | `ABI == 19`, `SDK == "0.0.5"` | `dotnet pack` (`WasmOffice` + `WasmOffice.Native.linux-x64`), `SmokeTest`, isolated NuGet restore + parameterless `WasmOfficeEngine.Load()` | `linux-arm64`, `osx-arm64`, `win-x64` packages in CI |
| Dart | `bindings/dart` | Linux x86_64 | `Dart SDK 3.14.0` (`hooks 2.2.0`, `dart:ffi`) | `ABI == 19`, `SDK == "0.0.5"` | `dart analyze --fatal-infos` (0 issues incl. `flutter-host`), `dart test` (1/1), clean non-git `dart pub publish --dry-run` (0 warnings, 12 KB) | `linux-arm64`, `darwin-arm64`, `windows-x64` in CI |
| Swift | `bindings/swift` | Pending | Not installed on Linux | `ABI == 19`, `SDK == "0.0.5"` | Source, SPM `Package.swift`, `CWasmOffice` module map, `package-xcframework.sh` syntax | Verified on `macos-15` (`darwin-arm64`) in CI `native-matrix` |
| Ruby | `bindings/ruby` | Linux x86_64 | `Ruby 3.3` (stdlib `fiddle`) | `ABI == 19`, `SDK == "0.0.5"` | Universal source gem + `x86_64-linux` native gem, isolated `GEM_HOME` test without `WASMOFFICE_NATIVE_LIB` (15 assertions, 0 failures) | `aarch64-linux`, `arm64-darwin`, `x64-mingw-ucrt` gems in CI |
| Elixir | `bindings/elixir` | Linux x86_64 | `OTP 27.3.4.9`, `Elixir 1.18.6` (`elixir_make`) | `ABI == 19`, `SDK == "0.0.5"` | Dirty-CPU NIF (`ERL_NIF_DIRTY_JOB_CPU_BOUND`) compiled cleanly, `mix test` (1/1), `mix hex.build` (19 KB) | `linux-arm64`, `darwin-arm64` in CI |
