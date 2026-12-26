package dev.wasmoffice;

/**
 * Native engine format codes matching {@code wasmoffice_format_t} in {@code wasmoffice.h}.
 */
public enum Format {
    INSPECT(0),
    DOCX(1),
    XLSX(2),
    PPTX(3),
    PDF(4),
    IMPORTER(5);

    private final int code;

    Format(int code) {
        this.code = code;
    }

    public int code() {
        return code;
    }
}
