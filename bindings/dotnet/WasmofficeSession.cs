using System.Runtime.InteropServices;
using System.Text;

namespace Wasmoffice;

public sealed class WasmofficeEngine
{
    public const int ExpectedAbiVersion = WasmofficeNative.ExpectedAbiVersion;
    public const string ExpectedSdkVersion = WasmofficeNative.ExpectedSdkVersion;
    public const long InputByteBudget = WasmofficeNative.InputByteBudget;

    private readonly WasmofficeNative _native;

    private WasmofficeEngine(WasmofficeNative native)
    {
        _native = native;
    }

    public int AbiVersion => _native.AbiVersion;
    public string SdkVersion => _native.SdkVersion;

    public static WasmofficeEngine Load(string libraryPath) => new(new WasmofficeNative(libraryPath));

    public static WasmofficeEngine LoadFromEnv()
    {
        string? env = Environment.GetEnvironmentVariable("WASMOFFICE_NATIVE_LIB");
        if (string.IsNullOrWhiteSpace(env))
        {
            throw new WasmofficeException("library", "library-missing", "WASMOFFICE_NATIVE_LIB is not set");
        }
        return Load(env);
    }

    public WasmofficeSession OpenSession(WasmofficeFormat format)
    {
        WasmofficeStatus st = _native.ContextNewFn(format, out IntPtr rawCtx);
        if (st != WasmofficeStatus.Ok)
        {
            throw WasmofficeException.FromStatus(st, $"Failed to create {format} context");
        }
        if (rawCtx == IntPtr.Zero)
        {
            throw new WasmofficeException("internal", "null-context", "Native runtime returned null context");
        }
        return new WasmofficeSession(_native, format, new WasmofficeContextHandle(rawCtx, _native.ContextFreeFn));
    }
}

public sealed class WasmofficeSession : IDisposable
{
    private readonly WasmofficeNative _native;
    private readonly WasmofficeContextHandle _handle;
    private readonly object _gate = new();
    private bool _disposed;

    public WasmofficeFormat Format { get; }

    internal WasmofficeSession(WasmofficeNative native, WasmofficeFormat format, WasmofficeContextHandle handle)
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
            throw new WasmofficeException("closed", "closed-session", "Session is closed");
        }
        IntPtr ptr = _handle.DangerousGetHandle();
        if (_native.ContextIsClosedFn(ptr) != 0)
        {
            throw new WasmofficeException("closed", "closed-session", "Session is closed");
        }
        return ptr;
    }

    private string LastErrorLocked(IntPtr ctx, string fallback)
    {
        if (_native.LastErrorFn(ctx, out IntPtr ptr, out nuint len) == WasmofficeStatus.Ok
            && ptr != IntPtr.Zero && len > 0)
        {
            return Marshal.PtrToStringUTF8(ptr, checked((int)len)) ?? fallback;
        }
        return fallback;
    }

    private byte[] CopyAndFreeOwned(ref WasmofficeOwnedBytes owned)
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
            throw new WasmofficeException("invalid-arg", "invalid-arg", "Font identity must be non-empty");
        }
        if (fontBytes.LongLength > WasmofficeNative.InputByteBudget)
        {
            throw new WasmofficeException("budget", "limit-exceeded", "Font bytes exceed 256 MiB budget");
        }
        byte[] idBytes = Encoding.UTF8.GetBytes(identity);
        lock (_gate)
        {
            IntPtr ctx = RequireOpenLocked();
            fixed (byte* fPtr = fontBytes)
            fixed (byte* idPtr = idBytes)
            {
                WasmofficeStatus st = _native.AddFontFn(
                    ctx,
                    fontBytes.Length == 0 ? null : fPtr,
                    (nuint)fontBytes.Length,
                    idPtr,
                    (nuint)idBytes.Length,
                    out WasmofficeOwnedBytes owned);
                if (st != WasmofficeStatus.Ok)
                {
                    string msg = LastErrorLocked(ctx, "wasmoffice_add_font failed");
                    _native.BytesFreeFn(ref owned);
                    throw WasmofficeException.FromStatus(st, msg);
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
            if (len > WasmofficeNative.InputByteBudget - total)
            {
                throw new WasmofficeException("budget", "limit-exceeded",
                    "Cumulative attachment bytes exceed 256 MiB budget");
            }
            total += len;
        }
        var pins = new GCHandle[attachments.Length];
        var slices = attachments.Length == 0 ? Array.Empty<WasmofficeSlice>() : new WasmofficeSlice[attachments.Length];
        try
        {
            for (int i = 0; i < attachments.Length; i++)
            {
                byte[] att = attachments[i];
                if (att.Length > 0)
                {
                    pins[i] = GCHandle.Alloc(att, GCHandleType.Pinned);
                    slices[i] = new WasmofficeSlice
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
                fixed (WasmofficeSlice* sPtr = slices)
                {
                    WasmofficeStatus st = _native.CallFn(
                        ctx,
                        reqBytes.Length == 0 ? null : rPtr,
                        (nuint)reqBytes.Length,
                        slices.Length == 0 ? null : sPtr,
                        (nuint)slices.Length,
                        out WasmofficeOwnedBytes owned);
                    if (st != WasmofficeStatus.Ok)
                    {
                        string msg = LastErrorLocked(ctx, "wasmoffice_call failed");
                        _native.BytesFreeFn(ref owned);
                        throw WasmofficeException.FromStatus(st, msg);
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
            throw new WasmofficeException("invalid-arg", "invalid-arg", $"Negative output slot: {slot}");
        }
        lock (_gate)
        {
            IntPtr ctx = RequireOpenLocked();
            WasmofficeStatus st = _native.TakeOutputFn(ctx, slot, out WasmofficeOwnedBytes owned, out int found);
            if (st != WasmofficeStatus.Ok)
            {
                string msg = LastErrorLocked(ctx, "wasmoffice_take_output failed");
                _native.BytesFreeFn(ref owned);
                throw WasmofficeException.FromStatus(st, msg);
            }
            byte[] data = CopyAndFreeOwned(ref owned);
            return found != 0 ? data : null;
        }
    }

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
