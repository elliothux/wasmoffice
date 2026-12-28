package dev.wasmoffice;

import java.io.IOException;
import java.io.InputStream;
import java.lang.foreign.Arena;
import java.lang.foreign.FunctionDescriptor;
import java.lang.foreign.Linker;
import java.lang.foreign.MemoryLayout;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.StructLayout;
import java.lang.foreign.SymbolLookup;
import java.lang.foreign.ValueLayout;
import java.lang.invoke.MethodHandle;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HexFormat;
import java.util.Locale;

/**
 * Java 22+ Foreign Function &amp; Memory loader enforcing ABI 20 and SDK version 0.0.5.
 * Requires {@code --enable-native-access=ALL-UNNAMED} at runtime; no {@code --enable-preview}.
 */
public final class WasmOfficeEngine {
    public static final int EXPECTED_ABI_VERSION = 20;
    public static final String EXPECTED_SDK_VERSION = "0.0.5";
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

    private WasmOfficeEngine(SymbolLookup lookup, Arena libraryArena) {
        this.libraryArena = libraryArena;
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
                throw WasmOfficeException.fromStatus(st, "wasmoffice_init failed");
            }
            this.abiVersion = (int) abiVersionFn.invokeExact();
            if (this.abiVersion != EXPECTED_ABI_VERSION) {
                throw new WasmOfficeException("library", "abi-mismatch",
                        "ABI mismatch: expected " + EXPECTED_ABI_VERSION + ", got " + this.abiVersion);
            }
            MemorySegment verPtr = (MemorySegment) sdkVersionFn.invokeExact();
            if (verPtr.equals(MemorySegment.NULL)) {
                throw new WasmOfficeException("library", "sdk-version-mismatch", "Native SDK version is null");
            }
            this.sdkVersion = verPtr.reinterpret(128).getString(0, StandardCharsets.UTF_8);
            if (!EXPECTED_SDK_VERSION.equals(this.sdkVersion)) {
                throw new WasmOfficeException("library", "sdk-version-mismatch",
                        "SDK version mismatch: expected " + EXPECTED_SDK_VERSION + ", got " + this.sdkVersion);
            }
        } catch (WasmOfficeException e) {
            throw e;
        } catch (Throwable t) {
            throw new WasmOfficeException("library", "init-failed", "Native init failed: " + t.getMessage());
        }
    }

    public static WasmOfficeEngine load(Path libraryPath) {
        if (!Files.isRegularFile(libraryPath)) {
            throw new WasmOfficeException("library", "library-missing", "Native library not found: " + libraryPath);
        }
        Arena arena = Arena.ofShared();
        return new WasmOfficeEngine(SymbolLookup.libraryLookup(libraryPath, arena), arena);
    }

    public static WasmOfficeEngine loadFromEnv() {
        String env = System.getenv("WASMOFFICE_NATIVE_LIB");
        if (env == null || env.isBlank()) {
            throw new WasmOfficeException("library", "library-missing",
                    "WASMOFFICE_NATIVE_LIB is not set");
        }
        return load(Path.of(env));
    }

    /**
     * Loads the native library automatically from {@code -Dwasmoffice.native.lib},
     * {@code WASMOFFICE_NATIVE_LIB}, the matching platform classifier JAR on the
     * classpath (verified with SHA-256), or the system library search path.
     */
    public static WasmOfficeEngine load() {
        String prop = System.getProperty("wasmoffice.native.lib");
        if (prop != null && !prop.isBlank()) {
            return load(Path.of(prop));
        }
        String env = System.getenv("WASMOFFICE_NATIVE_LIB");
        if (env != null && !env.isBlank()) {
            return load(Path.of(env));
        }
        Path extracted = extractBundledLibrary();
        if (extracted != null) {
            return load(extracted);
        }
        Arena arena = Arena.ofShared();
        String mapped = System.mapLibraryName("wasmoffice_native");
        try {
            return new WasmOfficeEngine(SymbolLookup.libraryLookup(mapped, arena), arena);
        } catch (IllegalArgumentException e) {
            arena.close();
            throw new WasmOfficeException(
                    "library",
                    "library-missing",
                    "Could not load " + mapped + ". Add dev.wasmoffice:wasmoffice:"
                            + EXPECTED_SDK_VERSION + ":" + detectClassifier()
                            + " to the classpath or set WASMOFFICE_NATIVE_LIB.");
        }
    }

    private static String detectClassifier() {
        String os = System.getProperty("os.name", "").toLowerCase(Locale.ROOT);
        String arch = System.getProperty("os.arch", "").toLowerCase(Locale.ROOT);
        String osKey = os.contains("win") ? "windows" : (os.contains("mac") || os.contains("darwin") ? "osx" : "linux");
        String archKey = (arch.equals("aarch64") || arch.equals("arm64")) ? "aarch64" : "x86_64";
        return osKey + "-" + archKey;
    }

    private static String nativeLibraryFilename() {
        String os = System.getProperty("os.name", "").toLowerCase(Locale.ROOT);
        if (os.contains("win")) {
            return "wasmoffice_native.dll";
        }
        if (os.contains("mac") || os.contains("darwin")) {
            return "libwasmoffice_native.dylib";
        }
        return "libwasmoffice_native.so";
    }

    private static Path extractBundledLibrary() {
        String classifier = detectClassifier();
        String libName = nativeLibraryFilename();
        String resourceBase = "/META-INF/wasmoffice-native/" + classifier + "/" + libName;
        try (InputStream libStream = WasmOfficeEngine.class.getResourceAsStream(resourceBase);
             InputStream shaStream = WasmOfficeEngine.class.getResourceAsStream(resourceBase + ".sha256")) {
            if (libStream == null) {
                return null;
            }
            if (shaStream == null) {
                throw new WasmOfficeException("library", "checksum-missing",
                        "Missing SHA-256 checksum resource for " + resourceBase);
            }
            byte[] libBytes = libStream.readAllBytes();
            String expectedSha = new String(shaStream.readAllBytes(), StandardCharsets.UTF_8)
                    .trim().split("\\s+")[0].toLowerCase(Locale.ROOT);
            String actualSha = sha256Hex(libBytes);
            if (!actualSha.equals(expectedSha)) {
                throw new WasmOfficeException("library", "checksum-mismatch",
                        "SHA-256 mismatch for " + resourceBase + ": expected " + expectedSha + ", got " + actualSha);
            }
            Path cacheDir = Path.of(System.getProperty("java.io.tmpdir"),
                    "wasmoffice-native-" + EXPECTED_SDK_VERSION + "-" + actualSha.substring(0, 16));
            Files.createDirectories(cacheDir);
            Path target = cacheDir.resolve(libName);
            if (!Files.isRegularFile(target) || !sha256Hex(Files.readAllBytes(target)).equals(actualSha)) {
                Path tmp = Files.createTempFile(cacheDir, libName + ".", ".tmp");
                Files.write(tmp, libBytes);
                Files.move(tmp, target, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
            }
            return target;
        } catch (IOException e) {
            throw new WasmOfficeException("library", "extract-failed",
                    "Failed to extract native library " + resourceBase + ": " + e.getMessage());
        }
    }

    private static String sha256Hex(byte[] data) {
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            return HexFormat.of().formatHex(md.digest(data));
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException("SHA-256 unavailable", e);
        }
    }

    public int abiVersion() {
        return abiVersion;
    }

    public String sdkVersion() {
        return sdkVersion;
    }

    public WasmOfficeSession openSession(Format format) {
        try (Arena arena = Arena.ofConfined()) {
            MemorySegment outCtx = arena.allocate(ValueLayout.ADDRESS);
            int st = (int) contextNewFn.invokeExact(format.code(), outCtx);
            if (st != 0) {
                throw WasmOfficeException.fromStatus(st, "Failed to create " + format + " context");
            }
            MemorySegment ctx = outCtx.get(ValueLayout.ADDRESS, 0);
            if (ctx.equals(MemorySegment.NULL)) {
                throw new WasmOfficeException("internal", "null-context", "Returned null context");
            }
            return new WasmOfficeSession(this, format, ctx);
        } catch (WasmOfficeException e) {
            throw e;
        } catch (Throwable t) {
            throw new WasmOfficeException("internal", "context-new-failed", t.getMessage());
        }
    }
}
