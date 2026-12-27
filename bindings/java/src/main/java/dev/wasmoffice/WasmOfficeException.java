package dev.wasmoffice;

/**
 * Typed exception raised for native library, ABI, lifecycle, or bridge failures.
 */
public final class WasmOfficeException extends RuntimeException {
    private final String kind;
    private final String code;

    public WasmOfficeException(String kind, String code, String message) {
        super("[" + kind + ":" + code + "] " + message);
        this.kind = kind;
        this.code = code;
    }

    public String kind() {
        return kind;
    }

    public String code() {
        return code;
    }

    static WasmOfficeException fromStatus(int status, String message) {
        return switch (status) {
            case 1 -> new WasmOfficeException("invalid-arg", "invalid-arg", message);
            case 2 -> new WasmOfficeException("invalid-utf8", "invalid-utf8", message);
            case 3 -> new WasmOfficeException("budget", "limit-exceeded", message);
            case 4 -> new WasmOfficeException("closed", "closed-session", message);
            case 5 -> new WasmOfficeException("not-found", "not-found", message);
            case 7 -> new WasmOfficeException("library", "not-initialized", message);
            default -> new WasmOfficeException("internal", "internal", message);
        };
    }
}
