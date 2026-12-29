using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace WasmOffice;

public sealed class WasmOfficeEngine
{
    public const int ExpectedAbiVersion = WasmOfficeNative.ExpectedAbiVersion;
    public const string ExpectedSdkVersion = WasmOfficeNative.ExpectedSdkVersion;
    public const long InputByteBudget = WasmOfficeNative.InputByteBudget;

    private readonly WasmOfficeNative _native;

    private WasmOfficeEngine(WasmOfficeNative native)
    {
        _native = native;
    }

    public int AbiVersion => _native.AbiVersion;
    public string SdkVersion => _native.SdkVersion;

    public static WasmOfficeEngine Load() => new(WasmOfficeNative.LoadDefault());

    public static WasmOfficeEngine Load(string libraryPath) => new(new WasmOfficeNative(libraryPath));

    public static WasmOfficeEngine LoadFromEnv()
    {
        string? env = Environment.GetEnvironmentVariable("WASMOFFICE_NATIVE_LIB");
        if (string.IsNullOrWhiteSpace(env))
        {
            throw new WasmOfficeException("library", "library-missing", "WASMOFFICE_NATIVE_LIB is not set");
        }
        return Load(env);
    }

    public WasmOfficeSession OpenSession(WasmOfficeFormat format)
    {
        WasmOfficeStatus st = _native.ContextNewFn(format, out IntPtr rawCtx);
        if (st != WasmOfficeStatus.Ok)
        {
            throw WasmOfficeException.FromStatus(st, $"Failed to create {format} context");
        }
        if (rawCtx == IntPtr.Zero)
        {
            throw new WasmOfficeException("internal", "null-context", "Native runtime returned null context");
        }
        return new WasmOfficeSession(_native, format, new WasmOfficeContextHandle(rawCtx, _native.ContextFreeFn));
    }
}

public sealed class WasmOfficeSession : IDisposable
{
    private readonly WasmOfficeNative _native;
    private readonly WasmOfficeContextHandle _handle;
    private readonly object _gate = new();
    private bool _disposed;

    public WasmOfficeFormat Format { get; }

    internal WasmOfficeSession(WasmOfficeNative native, WasmOfficeFormat format, WasmOfficeContextHandle handle)
    {
        _native = native;
        Format = format;
        _handle = handle;
    }

    public bool IsClosed
    {
        get
        {
            lock (_gate)
            {
                if (_disposed || _handle.IsInvalid || _handle.IsClosed)
                {
                    return true;
                }
                return _native.ContextIsClosedFn(_handle.DangerousGetHandle()) != 0;
            }
        }
    }

    private IntPtr RequireOpenLocked()
    {
        if (_disposed || _handle.IsInvalid || _handle.IsClosed)
        {
            throw new WasmOfficeException("closed", "closed-session", "Session is closed");
        }
        IntPtr ptr = _handle.DangerousGetHandle();
        if (_native.ContextIsClosedFn(ptr) != 0)
        {
            throw new WasmOfficeException("closed", "closed-session", "Session is closed");
        }
        return ptr;
    }

    private string LastErrorLocked(IntPtr ctx, string fallback)
    {
        if (_native.LastErrorFn(ctx, out IntPtr ptr, out nuint len) == WasmOfficeStatus.Ok
            && ptr != IntPtr.Zero && len > 0)
        {
            return Marshal.PtrToStringUTF8(ptr, checked((int)len)) ?? fallback;
        }
        return fallback;
    }

    private byte[] CopyAndFreeOwned(ref WasmOfficeOwnedBytes owned)
    {
        try
        {
            if (owned.Data == IntPtr.Zero || owned.Len == 0)
            {
                return Array.Empty<byte>();
            }
            byte[] buf = new byte[checked((int)owned.Len)];
            Marshal.Copy(owned.Data, buf, 0, buf.Length);
            return buf;
        }
        finally
        {
            _native.BytesFreeFn(ref owned);
        }
    }

    public unsafe string AddFont(byte[] fontBytes, string identity)
    {
        if (string.IsNullOrEmpty(identity))
        {
            throw new WasmOfficeException("invalid-arg", "invalid-arg", "Font identity must be non-empty");
        }
        if (fontBytes.LongLength > WasmOfficeNative.InputByteBudget)
        {
            throw new WasmOfficeException("budget", "limit-exceeded", "Font bytes exceed 256 MiB budget");
        }
        byte[] idBytes = Encoding.UTF8.GetBytes(identity);
        lock (_gate)
        {
            IntPtr ctx = RequireOpenLocked();
            fixed (byte* fPtr = fontBytes)
            fixed (byte* idPtr = idBytes)
            {
                WasmOfficeStatus st = _native.AddFontFn(
                    ctx,
                    fontBytes.Length == 0 ? null : fPtr,
                    (nuint)fontBytes.Length,
                    idPtr,
                    (nuint)idBytes.Length,
                    out WasmOfficeOwnedBytes owned);
                if (st != WasmOfficeStatus.Ok)
                {
                    string msg = LastErrorLocked(ctx, "wasmoffice_add_font failed");
                    _native.BytesFreeFn(ref owned);
                    throw WasmOfficeException.FromStatus(st, msg);
                }
                return Encoding.UTF8.GetString(CopyAndFreeOwned(ref owned));
            }
        }
    }

    public unsafe string CallJson(string requestJson, params byte[][] attachments)
    {
        byte[] reqBytes = Encoding.UTF8.GetBytes(requestJson);
        long total = 0;
        for (int i = 0; i < attachments.Length; i++)
        {
            long len = attachments[i].LongLength;
            if (len > WasmOfficeNative.InputByteBudget - total)
            {
                throw new WasmOfficeException("budget", "limit-exceeded",
                    "Cumulative attachment bytes exceed 256 MiB budget");
            }
            total += len;
        }
        var pins = new GCHandle[attachments.Length];
        var slices = attachments.Length == 0 ? Array.Empty<WasmOfficeSlice>() : new WasmOfficeSlice[attachments.Length];
        try
        {
            for (int i = 0; i < attachments.Length; i++)
            {
                byte[] att = attachments[i];
                if (att.Length > 0)
                {
                    pins[i] = GCHandle.Alloc(att, GCHandleType.Pinned);
                    slices[i] = new WasmOfficeSlice
                    {
                        Ptr = pins[i].AddrOfPinnedObject(),
                        Len = (nuint)att.Length,
                    };
                }
            }
            lock (_gate)
            {
                IntPtr ctx = RequireOpenLocked();
                fixed (byte* rPtr = reqBytes)
                fixed (WasmOfficeSlice* sPtr = slices)
                {
                    WasmOfficeStatus st = _native.CallFn(
                        ctx,
                        reqBytes.Length == 0 ? null : rPtr,
                        (nuint)reqBytes.Length,
                        slices.Length == 0 ? null : sPtr,
                        (nuint)slices.Length,
                        out WasmOfficeOwnedBytes owned);
                    if (st != WasmOfficeStatus.Ok)
                    {
                        string msg = LastErrorLocked(ctx, "wasmoffice_call failed");
                        _native.BytesFreeFn(ref owned);
                        throw WasmOfficeException.FromStatus(st, msg);
                    }
                    return Encoding.UTF8.GetString(CopyAndFreeOwned(ref owned));
                }
            }
        }
        finally
        {
            for (int i = 0; i < pins.Length; i++)
            {
                if (pins[i].IsAllocated)
                {
                    pins[i].Free();
                }
            }
        }
    }

    public byte[]? TakeOutput(int slot)
    {
        if (slot < 0)
        {
            throw new WasmOfficeException("invalid-arg", "invalid-arg", $"Negative output slot: {slot}");
        }
        lock (_gate)
        {
            IntPtr ctx = RequireOpenLocked();
            WasmOfficeStatus st = _native.TakeOutputFn(ctx, slot, out WasmOfficeOwnedBytes owned, out int found);
            if (st != WasmOfficeStatus.Ok)
            {
                string msg = LastErrorLocked(ctx, "wasmoffice_take_output failed");
                _native.BytesFreeFn(ref owned);
                throw WasmOfficeException.FromStatus(st, msg);
            }
            byte[] data = CopyAndFreeOwned(ref owned);
            return found != 0 ? data : null;
        }
    }

    public static bool IsPendingEnvelope(string responseJson)
    {
        if (string.IsNullOrWhiteSpace(responseJson))
        {
            return false;
        }
        try
        {
            using JsonDocument doc = JsonDocument.Parse(responseJson);
            JsonElement root = doc.RootElement;
            return root.ValueKind == JsonValueKind.Object
                && root.TryGetProperty("ok", out JsonElement okProp)
                && okProp.ValueKind == JsonValueKind.False
                && root.TryGetProperty("pending", out JsonElement pendingProp)
                && pendingProp.ValueKind == JsonValueKind.Object;
        }
        catch (JsonException)
        {
            return false;
        }
    }

    public string SetFontCatalog(string sourceKey, string kind, string manifestJson, string? trust = null)
    {
        var req = new JsonObject
        {
            ["operation"] = "setFontCatalog",
            ["sourceKey"] = sourceKey,
            ["kind"] = kind,
            ["manifestJson"] = manifestJson,
        };
        if (!string.IsNullOrEmpty(trust))
        {
            req["trust"] = trust;
        }
        return CallJson(req.ToJsonString());
    }

    public string SetFontPolicy(string policyJson)
    {
        JsonNode? parsed = string.IsNullOrWhiteSpace(policyJson) ? new JsonObject() : JsonNode.Parse(policyJson);
        if (parsed is not JsonObject obj)
        {
            throw new WasmOfficeException("invalid-arg", "invalid-arg", "policyJson must be a JSON object");
        }
        obj["operation"] = "setFontPolicy";
        return CallJson(obj.ToJsonString());
    }

    public string GetFontSnapshot() => CallJson("{\"operation\":\"getFontSnapshot\"}");

    public string SupplyFontResource(
        int operationId, int requestId, string status, byte[]? fontBytes = null, string? reason = null)
    {
        var req = new JsonObject
        {
            ["operation"] = "supplyFontResource",
            ["operationId"] = operationId,
            ["requestId"] = requestId,
            ["status"] = status,
        };
        if (fontBytes is not null)
        {
            req["bytes"] = 0;
        }
        if (!string.IsNullOrEmpty(reason))
        {
            req["reason"] = reason;
        }
        return fontBytes is not null ? CallJson(req.ToJsonString(), fontBytes) : CallJson(req.ToJsonString());
    }

    public string ResumeFontOperation(int operationId) =>
        CallJson($"{{\"operation\":\"resumeFontOperation\",\"operationId\":{operationId}}}");

    public string CancelFontOperation(int operationId) =>
        CallJson($"{{\"operation\":\"cancelFontOperation\",\"operationId\":{operationId}}}");

    public void Dispose()
    {
        lock (_gate)
        {
            if (_disposed)
            {
                return;
            }
            _disposed = true;
            if (!_handle.IsInvalid && !_handle.IsClosed)
            {
                _native.ContextCloseFn(_handle.DangerousGetHandle());
            }
            _handle.Dispose();
        }
    }
}
