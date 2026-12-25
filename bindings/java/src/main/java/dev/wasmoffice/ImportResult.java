package dev.wasmoffice;

import java.util.Optional;

/**
 * Typed result record for {@code Format.IMPORTER} external document conversion.
 */
public record ImportResult(
        String responseJson,
        byte[] packageBytes,
        Optional<byte[]> previewPdfBytes) {}
