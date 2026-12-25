package dev.wasmoffice;

import java.lang.foreign.Arena;
import java.lang.foreign.FunctionDescriptor;
import java.lang.foreign.Linker;
import java.lang.foreign.MemoryLayout;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.StructLayout;
import java.lang.foreign.SymbolLookup;
import java.lang.foreign.ValueLayout;
import java.lang.invoke.MethodHandle;
import java.nio.file.Files;
import java.nio.file.Path;

/**
 * Java 21 Foreign Function &amp; Memory loader enforcing ABI 19 and SDK version 0.0.3.
 * Compile and run on JDK 21 with {@code --enable-preview}.
 */
public final class WasmofficeEngine {
    public static final int EXPECTED_ABI_VERSION = 19;
    public static final String EXPECTED_SDK_VERSION = "0.0.3";
    public static final long INPUT_BYTE_BUDGET = 268_435_456L;

    static final StructLayout SLICE_LAYOUT = MemoryLayout.structLayout(
            ValueLayout.ADDRESS.withName("ptr"),
            ValueLayout.JAVA_LONG.withName("len"));
    static final StructLayout OWNED_BYTES_LAYOUT = MemoryLayout.structLayout(
            ValueLayout.ADDRESS.withName("data"),
            ValueLayout.JAVA_LONG.withName("len"));

    private final Arena libraryArena;
    final MethodHandle abiVersionFn;
    final MethodHandle sdkVersionFn;
    final MethodHandle initFn;
    final MethodHandle contextNewFn;
    final MethodHandle contextCloseFn;
    final MethodHandle contextFreeFn;
    final MethodHandle contextIsClosedFn;
    final MethodHandle addFontFn;
    final MethodHandle callFn;
    final MethodHandle takeOutputFn;
    final MethodHandle lastErrorFn;
    final MethodHandle bytesFreeFn;

    private final int abiVersion;
    private final String sdkVersion;

    private WasmofficeEngine(Path libraryPath) {
        if (!Files.isRegularFile(libraryPath)) {
            throw new WasmofficeException("library", "library-missing", "Native library not found: " + libraryPath);
        }
        this.libraryArena = Arena.ofShared();
        SymbolLookup lookup = SymbolLookup.libraryLookup(libraryPath, libraryArena);
        Linker linker = Linker.nativeLinker();

        this.abiVersionFn = linker.downcallHandle(lookup.find("wasmoffice_abi_version").orElseThrow(),
                FunctionDescriptor.of(ValueLayout.JAVA_INT));
        this.sdkVersionFn = linker.downcallHandle(lookup.find("wasmoffice_sdk_version").orElseThrow(),
                FunctionDescriptor.of(ValueLayout.ADDRESS));
        this.initFn = linker.downcallHandle(lookup.find("wasmoffice_init").orElseThrow(),
                FunctionDescriptor.of(ValueLayout.JAVA_INT));
        this.contextNewFn = linker.downcallHandle(lookup.find("wasmoffice_context_new").orElseThrow(),
                FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.JAVA_INT, ValueLayout.ADDRESS));
        this.contextCloseFn = linker.downcallHandle(lookup.find("wasmoffice_context_close").orElseThrow(),
                FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.ADDRESS));
        this.contextFreeFn = linker.downcallHandle(lookup.find("wasmoffice_context_free").orElseThrow(),
                FunctionDescriptor.ofVoid(ValueLayout.ADDRESS));
        this.contextIsClosedFn = linker.downcallHandle(lookup.find("wasmoffice_context_is_closed").orElseThrow(),
                FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.ADDRESS));
        this.addFontFn = linker.downcallHandle(lookup.find("wasmoffice_add_font").orElseThrow(),
                FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.ADDRESS, ValueLayout.ADDRESS,
                        ValueLayout.JAVA_LONG, ValueLayout.ADDRESS, ValueLayout.JAVA_LONG, ValueLayout.ADDRESS));
        this.callFn = linker.downcallHandle(lookup.find("wasmoffice_call").orElseThrow(),
                FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.ADDRESS, ValueLayout.ADDRESS,
                        ValueLayout.JAVA_LONG, ValueLayout.ADDRESS, ValueLayout.JAVA_LONG, ValueLayout.ADDRESS));
        this.takeOutputFn = linker.downcallHandle(lookup.find("wasmoffice_take_output").orElseThrow(),
                FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.ADDRESS, ValueLayout.JAVA_INT,
                        ValueLayout.ADDRESS, ValueLayout.ADDRESS));
        this.lastErrorFn = linker.downcallHandle(lookup.find("wasmoffice_last_error").orElseThrow(),
                FunctionDescriptor.of(ValueLayout.JAVA_INT, ValueLayout.ADDRESS, ValueLayout.ADDRESS,
                        ValueLayout.ADDRESS));
        this.bytesFreeFn = linker.downcallHandle(lookup.find("wasmoffice_bytes_free").orElseThrow(),
                FunctionDescriptor.ofVoid(ValueLayout.ADDRESS));

        try {
            int st = (int) initFn.invokeExact();
            if (st != 0) {
                throw WasmofficeException.fromStatus(st, "wasmoffice_init failed");
            }
            this.abiVersion = (int) abiVersionFn.invokeExact();
            if (this.abiVersion != EXPECTED_ABI_VERSION) {
                throw new WasmofficeException("library", "abi-mismatch",
                        "ABI mismatch: expected " + EXPECTED_ABI_VERSION + ", got " + this.abiVersion);
            }
            MemorySegment verPtr = (MemorySegment) sdkVersionFn.invokeExact();
            if (verPtr.equals(MemorySegment.NULL)) {
                throw new WasmofficeException("library", "sdk-version-mismatch", "Native SDK version is null");
            }
            this.sdkVersion = verPtr.reinterpret(128).getUtf8String(0);
            if (!EXPECTED_SDK_VERSION.equals(this.sdkVersion)) {
                throw new WasmofficeException("library", "sdk-version-mismatch",
                        "SDK version mismatch: expected " + EXPECTED_SDK_VERSION + ", got " + this.sdkVersion);
            }
        } catch (WasmofficeException e) {
            throw e;
        } catch (Throwable t) {
            throw new WasmofficeException("library", "init-failed", "Native init failed: " + t.getMessage());
        }
    }

    public static WasmofficeEngine load(Path libraryPath) {
        return new WasmofficeEngine(libraryPath);
    }

    public static WasmofficeEngine loadFromEnv() {
        String env = System.getenv("WASMOFFICE_NATIVE_LIB");
        if (env == null || env.isBlank()) {
            throw new WasmofficeException("library", "library-missing",
                    "WASMOFFICE_NATIVE_LIB is not set");
        }
        return load(Path.of(env));
    }

    public int abiVersion() {
        return abiVersion;
    }

    public String sdkVersion() {
        return sdkVersion;
    }

    public WasmofficeSession openSession(Format format) {
        try (Arena arena = Arena.ofConfined()) {
            MemorySegment outCtx = arena.allocate(ValueLayout.ADDRESS);
            int st = (int) contextNewFn.invokeExact(format.code(), outCtx);
            if (st != 0) {
                throw WasmofficeException.fromStatus(st, "Failed to create " + format + " context");
            }
            MemorySegment ctx = outCtx.get(ValueLayout.ADDRESS, 0);
            if (ctx.equals(MemorySegment.NULL)) {
                throw new WasmofficeException("internal", "null-context", "Returned null context");
            }
            return new WasmofficeSession(this, format, ctx);
        } catch (WasmofficeException e) {
            throw e;
        } catch (Throwable t) {
            throw new WasmofficeException("internal", "context-new-failed", t.getMessage());
        }
    }
}
