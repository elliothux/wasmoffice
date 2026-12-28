# wasmoffice Java Bindings (JDK 22+ FFM)

Thin Java 22+ Foreign Function & Memory (`java.lang.foreign`) wrapper over `libwasmoffice_native.{so,dylib,dll}` (`ABI 20`, SDK version `0.0.6`).

- Uses `AutoCloseable` `WasmOfficeSession` and typed `record` (`ImportResult`) without JNI C stubs.
- On JDK 22+ (CI pins 25 LTS), compile and run with `--enable-native-access=ALL-UNNAMED` (no `--enable-preview`).

## Compile & run smoke test

```bash
javac --release 21 --enable-preview -d /tmp/wo-java \
  src/main/java/dev/wasmoffice/*.java src/test/java/dev/wasmoffice/WasmOfficeSmokeTest.java
WASMOFFICE_NATIVE_LIB=/path/to/libwasmoffice_native.so \
  java --enable-preview --enable-native-access=ALL-UNNAMED -cp /tmp/wo-java WasmOfficeSmokeTest
```
