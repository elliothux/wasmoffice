package dev.wasmoffice;

import java.lang.foreign.Arena;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.ValueLayout;
import java.nio.charset.StandardCharsets;
import java.util.Optional;

/**
 * Isolated {@link AutoCloseable} document session backed by a single native context.
 */
public final class WasmOfficeSession implements AutoCloseable {
    private final WasmOfficeEngine engine;
    private final Format format;
    private MemorySegment ctx;

    WasmOfficeSession(WasmOfficeEngine engine, Format format, MemorySegment ctx) {
        this.engine = engine;
        this.format = format;
        this.ctx = ctx;
    }

    public Format format() {
        return format;
    }

    public synchronized boolean isClosed() {
        if (ctx == null || ctx.equals(MemorySegment.NULL)) {
            return true;
        }
        try {
            return ((int) engine.contextIsClosedFn.invokeExact(ctx)) != 0;
        } catch (Throwable t) {
            return true;
        }
    }

    private MemorySegment requireOpenLocked() {
        if (ctx == null || ctx.equals(MemorySegment.NULL)) {
            throw new WasmOfficeException("closed", "closed-session", "Session is closed");
        }
        try {
            if (((int) engine.contextIsClosedFn.invokeExact(ctx)) != 0) {
                throw new WasmOfficeException("closed", "closed-session", "Session is closed");
            }
            return ctx;
        } catch (WasmOfficeException e) {
            throw e;
        } catch (Throwable t) {
            throw new WasmOfficeException("internal", "is-closed-failed", t.getMessage());
        }
    }

    private String lastErrorLocked(MemorySegment handle, String fallback) {
        try (Arena arena = Arena.ofConfined()) {
            MemorySegment outPtr = arena.allocate(ValueLayout.ADDRESS);
            MemorySegment outLen = arena.allocate(ValueLayout.JAVA_LONG);
            int st = (int) engine.lastErrorFn.invokeExact(handle, outPtr, outLen);
            if (st == 0) {
                long len = outLen.get(ValueLayout.JAVA_LONG, 0);
                MemorySegment ptr = outPtr.get(ValueLayout.ADDRESS, 0);
                if (!ptr.equals(MemorySegment.NULL) && len > 0) {
                    byte[] bytes = ptr.reinterpret(len).toArray(ValueLayout.JAVA_BYTE);
                    return new String(bytes, StandardCharsets.UTF_8);
                }
            }
        } catch (Throwable ignored) {
        }
        return fallback;
    }

    private byte[] copyAndFreeOwned(MemorySegment owned) {
        try {
            MemorySegment data = owned.get(ValueLayout.ADDRESS, 0);
            long len = owned.get(ValueLayout.JAVA_LONG, ValueLayout.ADDRESS.byteSize());
            if (data.equals(MemorySegment.NULL) || len <= 0) {
                return new byte[0];
            }
            return data.reinterpret(len).toArray(ValueLayout.JAVA_BYTE);
        } finally {
            try {
                engine.bytesFreeFn.invokeExact(owned);
            } catch (Throwable ignored) {
            }
        }
    }

    public synchronized String addFont(byte[] fontBytes, String identity) {
        if (identity == null || identity.isEmpty()) {
            throw new WasmOfficeException("invalid-arg", "invalid-arg", "Font identity must be non-empty");
        }
        if (fontBytes.length > WasmOfficeEngine.INPUT_BYTE_BUDGET) {
            throw new WasmOfficeException("budget", "limit-exceeded", "Font bytes exceed 256 MiB budget");
        }
        MemorySegment handle = requireOpenLocked();
        byte[] idBytes = identity.getBytes(StandardCharsets.UTF_8);
        try (Arena arena = Arena.ofConfined()) {
            MemorySegment fSeg = fontBytes.length == 0
                    ? MemorySegment.NULL
                    : arena.allocateFrom(ValueLayout.JAVA_BYTE, fontBytes);
            MemorySegment idSeg = arena.allocateFrom(ValueLayout.JAVA_BYTE, idBytes);
            MemorySegment owned = arena.allocate(WasmOfficeEngine.OWNED_BYTES_LAYOUT);
            int st = (int) engine.addFontFn.invokeExact(
                    handle, fSeg, (long) fontBytes.length, idSeg, (long) idBytes.length, owned);
            if (st != 0) {
                String msg = lastErrorLocked(handle, "wasmoffice_add_font failed");
                engine.bytesFreeFn.invokeExact(owned);
                throw WasmOfficeException.fromStatus(st, msg);
            }
            return new String(copyAndFreeOwned(owned), StandardCharsets.UTF_8);
        } catch (WasmOfficeException e) {
            throw e;
        } catch (Throwable t) {
            throw new WasmOfficeException("internal", "add-font-failed", t.getMessage());
        }
    }

    public synchronized String callJson(String requestJson, byte[]... attachments) {
        MemorySegment handle = requireOpenLocked();
        byte[] reqBytes = requestJson.getBytes(StandardCharsets.UTF_8);
        long total = 0;
        for (byte[] att : attachments) {
            if (att.length > WasmOfficeEngine.INPUT_BYTE_BUDGET - total) {
                throw new WasmOfficeException("budget", "limit-exceeded",
                        "Cumulative attachment bytes exceed 256 MiB budget");
            }
            total += att.length;
        }
        try (Arena arena = Arena.ofConfined()) {
            MemorySegment reqSeg = reqBytes.length == 0
                    ? MemorySegment.NULL
                    : arena.allocateFrom(ValueLayout.JAVA_BYTE, reqBytes);
            MemorySegment sliceArr = MemorySegment.NULL;
            if (attachments.length > 0) {
                sliceArr = arena.allocate(WasmOfficeEngine.SLICE_LAYOUT, attachments.length);
                long stride = WasmOfficeEngine.SLICE_LAYOUT.byteSize();
                for (int i = 0; i < attachments.length; i++) {
                    byte[] att = attachments[i];
                    MemorySegment ptr = att.length == 0
                            ? MemorySegment.NULL
                            : arena.allocateFrom(ValueLayout.JAVA_BYTE, att);
                    long off = i * stride;
                    sliceArr.set(ValueLayout.ADDRESS, off, ptr);
                    sliceArr.set(ValueLayout.JAVA_LONG, off + ValueLayout.ADDRESS.byteSize(), att.length);
                }
            }
            MemorySegment owned = arena.allocate(WasmOfficeEngine.OWNED_BYTES_LAYOUT);
            int st = (int) engine.callFn.invokeExact(
                    handle, reqSeg, (long) reqBytes.length, sliceArr, (long) attachments.length, owned);
            if (st != 0) {
                String msg = lastErrorLocked(handle, "wasmoffice_call failed");
                engine.bytesFreeFn.invokeExact(owned);
                throw WasmOfficeException.fromStatus(st, msg);
            }
            return new String(copyAndFreeOwned(owned), StandardCharsets.UTF_8);
        } catch (WasmOfficeException e) {
            throw e;
        } catch (Throwable t) {
            throw new WasmOfficeException("internal", "call-failed", t.getMessage());
        }
    }

    public synchronized Optional<byte[]> takeOutput(int slot) {
        if (slot < 0) {
            throw new WasmOfficeException("invalid-arg", "invalid-arg", "Negative output slot: " + slot);
        }
        MemorySegment handle = requireOpenLocked();
        try (Arena arena = Arena.ofConfined()) {
            MemorySegment owned = arena.allocate(WasmOfficeEngine.OWNED_BYTES_LAYOUT);
            MemorySegment found = arena.allocate(ValueLayout.JAVA_INT);
            int st = (int) engine.takeOutputFn.invokeExact(handle, slot, owned, found);
            if (st != 0) {
                String msg = lastErrorLocked(handle, "wasmoffice_take_output failed");
                engine.bytesFreeFn.invokeExact(owned);
                throw WasmOfficeException.fromStatus(st, msg);
            }
            byte[] bytes = copyAndFreeOwned(owned);
            return found.get(ValueLayout.JAVA_INT, 0) != 0 ? Optional.of(bytes) : Optional.empty();
        } catch (WasmOfficeException e) {
            throw e;
        } catch (Throwable t) {
            throw new WasmOfficeException("internal", "take-output-failed", t.getMessage());
        }
    }

    /**
     * Checks whether a raw bridge response JSON is an ABI 20 Pull pending envelope
     * ({@code {"ok":false,"pending":{...}}}).
     */
    public static boolean isPendingEnvelope(String responseJson) {
        if (responseJson == null) {
            return false;
        }
        String compact = responseJson.replaceAll("\\s+", "");
        return compact.startsWith("{\"ok\":false,\"pending\":{")
                || (compact.startsWith("{\"pending\":{") && compact.endsWith(",\"ok\":false}"));
    }

    public String setFontCatalog(String sourceKey, String kind, String manifestJson, String trust) {
        StringBuilder sb = new StringBuilder();
        sb.append("{\"operation\":\"setFontCatalog\",\"sourceKey\":")
                .append(jsonQuote(sourceKey))
                .append(",\"kind\":")
                .append(jsonQuote(kind));
        if (trust != null && !trust.isEmpty()) {
            sb.append(",\"trust\":").append(jsonQuote(trust));
        }
        sb.append(",\"manifestJson\":").append(jsonQuote(manifestJson)).append('}');
        return callJson(sb.toString());
    }

    public String setFontPolicy(String policyJson) {
        String trimmed = policyJson == null ? "{}" : policyJson.trim();
        if (!trimmed.startsWith("{") || !trimmed.endsWith("}")) {
            throw new WasmOfficeException("invalid-arg", "invalid-arg", "policyJson must be a JSON object");
        }
        String body = trimmed.substring(1, trimmed.length() - 1).trim();
        String req = body.isEmpty()
                ? "{\"operation\":\"setFontPolicy\"}"
                : "{\"operation\":\"setFontPolicy\"," + body + "}";
        return callJson(req);
    }

    public String getFontSnapshot() {
        return callJson("{\"operation\":\"getFontSnapshot\"}");
    }

    public String supplyFontResource(
            int operationId, int requestId, String status, byte[] fontBytes, String reason) {
        StringBuilder sb = new StringBuilder();
        sb.append("{\"operation\":\"supplyFontResource\",\"operationId\":")
                .append(operationId)
                .append(",\"requestId\":")
                .append(requestId)
                .append(",\"status\":")
                .append(jsonQuote(status));
        if (fontBytes != null) {
            sb.append(",\"bytes\":0");
        }
        if (reason != null && !reason.isEmpty()) {
            sb.append(",\"reason\":").append(jsonQuote(reason));
        }
        sb.append('}');
        return fontBytes != null ? callJson(sb.toString(), fontBytes) : callJson(sb.toString());
    }

    public String resumeFontOperation(int operationId) {
        return callJson("{\"operation\":\"resumeFontOperation\",\"operationId\":" + operationId + "}");
    }

    public String cancelFontOperation(int operationId) {
        return callJson("{\"operation\":\"cancelFontOperation\",\"operationId\":" + operationId + "}");
    }

    private static String jsonQuote(String value) {
        String raw = value == null ? "" : value;
        StringBuilder out = new StringBuilder(raw.length() + 2);
        out.append('"');
        for (int i = 0; i < raw.length(); i++) {
            char ch = raw.charAt(i);
            switch (ch) {
                case '"' -> out.append("\\\"");
                case '\\' -> out.append("\\\\");
                case '\b' -> out.append("\\b");
                case '\f' -> out.append("\\f");
                case '\n' -> out.append("\\n");
                case '\r' -> out.append("\\r");
                case '\t' -> out.append("\\t");
                default -> {
                    if (ch < 0x20) {
                        out.append(String.format("\\u%04x", (int) ch));
                    } else {
                        out.append(ch);
                    }
                }
            }
        }
        out.append('"');
        return out.toString();
    }

    @Override
    public synchronized void close() {
        if (ctx == null || ctx.equals(MemorySegment.NULL)) {
            return;
        }
        MemorySegment handle = ctx;
        ctx = null;
        try {
            engine.contextCloseFn.invokeExact(handle);
        } catch (Throwable ignored) {
        } finally {
            try {
                engine.contextFreeFn.invokeExact(handle);
            } catch (Throwable ignored) {
            }
        }
    }
}
