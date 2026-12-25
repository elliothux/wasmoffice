package dev.wasmoffice;

/**
 * Typed exception raised for native library, ABI, lifecycle, or bridge failures.
 */
public final class WasmofficeException extends RuntimeException {
    private final String kind;
    private final String code;

    public WasmofficeException(String kind, String code, String message) {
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

    static WasmofficeException fromStatus(int status, String message) {
        return switch (status) {
            case 1 -> new WasmofficeException("invalid-arg", "invalid-arg", message);
            case 2 -> new WasmofficeException("invalid-utf8", "invalid-utf8", message);
            case 3 -> new WasmofficeException("budget", "limit-exceeded", message);
            case 4 -> new WasmofficeException("closed", "closed-session", message);
            case 5 -> new WasmofficeException("not-found", "not-found", message);
            case 7 -> new WasmofficeException("library", "not-initialized", message);
            default -> new WasmofficeException("internal", "internal", message);
        };
    }
}
