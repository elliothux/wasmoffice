# wasmoffice Java Bindings (JDK 21 FFM)

Thin Java 21 Foreign Function & Memory (`java.lang.foreign`) wrapper over `libwasmoffice_native.{so,dylib,dll}` (`ABI 19`, SDK version `0.0.4`).

- Uses `AutoCloseable` `WasmofficeSession` and typed `record` (`ImportResult`) without JNI C stubs.
- On JDK 21, compile and run with `--enable-preview --enable-native-access=ALL-UNNAMED`.

## Compile & run smoke test

```bash
javac --release 21 --enable-preview -d /tmp/wo-java \
  src/main/java/dev/wasmoffice/*.java src/test/java/dev/wasmoffice/WasmofficeSmokeTest.java
WASMOFFICE_NATIVE_LIB=/path/to/libwasmoffice_native.so \
  java --enable-preview --enable-native-access=ALL-UNNAMED -cp /tmp/wo-java WasmofficeSmokeTest
```
