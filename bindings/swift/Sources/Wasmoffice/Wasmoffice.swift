import CWasmoffice
import Foundation

public enum WasmofficeConstants {
    public static let expectedABIVersion: Int32 = 19
    public static let expectedSDKVersion: String = "0.0.4"
    public static let inputByteBudget: Int = 268_435_456
}

public enum WasmofficeFormat: Int32 {
    case inspect = 0
    case docx = 1
    case xlsx = 2
    case pptx = 3
    case pdf = 4
    case importer = 5
}

public enum WasmofficeError: Error, LocalizedError {
    case library(code: String, message: String)
    case invalidArg(String)
    case invalidUTF8(String)
    case budgetExceeded(String)
    case closedSession(String)
    case notFound(String)
    case bridge(code: String, message: String)
    case internalError(code: String, message: String)

    public var errorDescription: String? {
        switch self {
        case let .library(code, message): return "[library:\(code)] \(message)"
        case let .invalidArg(message): return "[invalid-arg] \(message)"
        case let .invalidUTF8(message): return "[invalid-utf8] \(message)"
        case let .budgetExceeded(message): return "[budget] \(message)"
        case let .closedSession(message): return "[closed] \(message)"
        case let .notFound(message): return "[not-found] \(message)"
        case let .bridge(code, message): return "[bridge:\(code)] \(message)"
        case let .internalError(code, message): return "[internal:\(code)] \(message)"
        }
    }

    static func fromStatus(_ status: wasmoffice_status_t, _ message: String) -> WasmofficeError {
        switch status {
        case WASMOFFICE_ERR_INVALID_ARG: return .invalidArg(message)
        case WASMOFFICE_ERR_INVALID_UTF8: return .invalidUTF8(message)
        case WASMOFFICE_ERR_BUDGET_EXCEEDED: return .budgetExceeded(message)
        case WASMOFFICE_ERR_CLOSED_CONTEXT: return .closedSession(message)
        case WASMOFFICE_ERR_NOT_FOUND: return .notFound(message)
        case WASMOFFICE_ERR_NOT_INITIALIZED: return .library(code: "not-initialized", message: message)
        default: return .internalError(code: "internal", message: message)
        }
    }
}

public enum WasmofficeRuntime {
    private static let lock = NSLock()
    private static var initialized = false

    public static func initialize() throws {
        lock.lock()
        defer { lock.unlock() }
        if initialized {
            return
        }
        let status = wasmoffice_init()
        guard status == WASMOFFICE_OK else {
            throw WasmofficeError.fromStatus(status, "wasmoffice_init failed")
        }
        let abi = wasmoffice_abi_version()
        guard abi == WasmofficeConstants.expectedABIVersion else {
            throw WasmofficeError.library(
                code: "abi-mismatch",
                message: "ABI mismatch: expected \(WasmofficeConstants.expectedABIVersion), got \(abi)"
            )
        }
        guard let cVersion = wasmoffice_sdk_version() else {
            throw WasmofficeError.library(
                code: "sdk-version-mismatch",
                message: "Native SDK version returned null"
            )
        }
        let version = String(cString: cVersion)
        guard version == WasmofficeConstants.expectedSDKVersion else {
            throw WasmofficeError.library(
                code: "sdk-version-mismatch",
                message: "SDK version mismatch: expected \(WasmofficeConstants.expectedSDKVersion), got \(version)"
            )
        }
        initialized = true
    }
}

/// Isolated native document session with explicit `close()` and `deinit` cleanup.
public final class WasmofficeSession {
    public let format: WasmofficeFormat
    private let lock = NSLock()
    private var ctx: OpaquePointer?

    public init(format: WasmofficeFormat) throws {
        try WasmofficeRuntime.initialize()
        var outCtx: OpaquePointer?
        let status = wasmoffice_context_new(wasmoffice_format_t(rawValue: UInt32(format.rawValue)), &outCtx)
        guard status == WASMOFFICE_OK else {
            throw WasmofficeError.fromStatus(status, "Failed to create \(format) context")
        }
        guard let created = outCtx else {
            throw WasmofficeError.internalError(code: "null-context", message: "Native runtime returned null context")
        }
        self.format = format
        self.ctx = created
    }

    deinit {
        close()
    }

    public var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let ctx else { return true }
        return wasmoffice_context_is_closed(ctx) != 0
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        guard let handle = ctx else { return }
        ctx = nil
        _ = wasmoffice_context_close(handle)
        wasmoffice_context_free(handle)
    }

    private func requireOpenLocked() throws -> OpaquePointer {
        guard let handle = ctx, wasmoffice_context_is_closed(handle) == 0 else {
            throw WasmofficeError.closedSession("Session is closed")
        }
        return handle
    }

    private func lastErrorLocked(_ handle: OpaquePointer, fallback: String) -> String {
        var ptr: UnsafePointer<UInt8>?
        var len: Int = 0
        if wasmoffice_last_error(handle, &ptr, &len) == WASMOFFICE_OK, let p = ptr, len > 0 {
            let data = Data(bytes: p, count: len)
            if let text = String(data: data, encoding: .utf8), !text.isEmpty {
                return text
            }
        }
        return fallback
    }

    private func copyAndFree(_ owned: inout wasmoffice_owned_bytes_t) -> Data {
        defer { wasmoffice_bytes_free(&owned) }
        guard let ptr = owned.data, owned.len > 0 else {
            return Data()
        }
        return Data(bytes: ptr, count: owned.len)
    }

    public func addFont(fontData: Data, identity: String) throws -> Data {
        guard !identity.isEmpty else {
            throw WasmofficeError.invalidArg("Font identity must be non-empty")
        }
        guard fontData.count <= WasmofficeConstants.inputByteBudget else {
            throw WasmofficeError.budgetExceeded("Font bytes exceed 256 MiB budget")
        }
        let idData = Data(identity.utf8)
        lock.lock()
        defer { lock.unlock() }
        let handle = try requireOpenLocked()
        var owned = wasmoffice_owned_bytes_t(data: nil, len: 0)
        let status: wasmoffice_status_t = fontData.withUnsafeBytes { fontRaw in
            idData.withUnsafeBytes { idRaw in
                wasmoffice_add_font(
                    handle,
                    fontRaw.bindMemory(to: UInt8.self).baseAddress,
                    fontData.count,
                    idRaw.bindMemory(to: UInt8.self).baseAddress,
                    idData.count,
                    &owned
                )
            }
        }
        guard status == WASMOFFICE_OK else {
            let msg = lastErrorLocked(handle, fallback: "wasmoffice_add_font failed")
            wasmoffice_bytes_free(&owned)
            throw WasmofficeError.fromStatus(status, msg)
        }
        return copyAndFree(&owned)
    }

    public func callJSON(requestData: Data, attachments: [Data] = []) throws -> Data {
        var total = 0
        for att in attachments {
            guard att.count <= WasmofficeConstants.inputByteBudget - total else {
                throw WasmofficeError.budgetExceeded("Cumulative attachment bytes exceed 256 MiB budget")
            }
            total += att.count
        }
        lock.lock()
        defer { lock.unlock() }
        let handle = try requireOpenLocked()
        var owned = wasmoffice_owned_bytes_t(data: nil, len: 0)
        var status: wasmoffice_status_t = WASMOFFICE_ERR_INTERNAL

        // Keep all attachment buffers pinned for the synchronous C call.
        func withAttachmentSlices(
            _ index: Int,
            _ built: inout [wasmoffice_slice_t],
            _ body: ([wasmoffice_slice_t]) -> Void
        ) {
            if index == attachments.count {
                body(built)
                return
            }
            attachments[index].withUnsafeBytes { raw in
                built.append(
                    wasmoffice_slice_t(
                        ptr: raw.bindMemory(to: UInt8.self).baseAddress,
                        len: attachments[index].count
                    )
                )
                withAttachmentSlices(index + 1, &built, body)
            }
        }

        var slices: [wasmoffice_slice_t] = []
        slices.reserveCapacity(attachments.count)
        requestData.withUnsafeBytes { reqRaw in
            withAttachmentSlices(0, &slices) { pinnedSlices in
                pinnedSlices.withUnsafeBufferPointer { sliceBuf in
                    status = wasmoffice_call(
                        handle,
                        reqRaw.bindMemory(to: UInt8.self).baseAddress,
                        requestData.count,
                        sliceBuf.baseAddress,
                        sliceBuf.count,
                        &owned
                    )
                }
            }
        }
        guard status == WASMOFFICE_OK else {
            let msg = lastErrorLocked(handle, fallback: "wasmoffice_call failed")
            wasmoffice_bytes_free(&owned)
            throw WasmofficeError.fromStatus(status, msg)
        }
        return copyAndFree(&owned)
    }

    public func takeOutput(slot: Int32) throws -> Data? {
        guard slot >= 0 else {
            throw WasmofficeError.invalidArg("Negative output slot: \(slot)")
        }
        lock.lock()
        defer { lock.unlock() }
        let handle = try requireOpenLocked()
        var owned = wasmoffice_owned_bytes_t(data: nil, len: 0)
        var found: Int32 = 0
        let status = wasmoffice_take_output(handle, slot, &owned, &found)
        guard status == WASMOFFICE_OK else {
            let msg = lastErrorLocked(handle, fallback: "wasmoffice_take_output failed")
            wasmoffice_bytes_free(&owned)
            throw WasmofficeError.fromStatus(status, msg)
        }
        let data = copyAndFree(&owned)
        return found != 0 ? data : nil
    }
}
