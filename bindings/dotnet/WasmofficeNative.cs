using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Wasmoffice;

public enum WasmofficeFormat : int
{
    Inspect = 0,
    Docx = 1,
    Xlsx = 2,
    Pptx = 3,
    Pdf = 4,
    Importer = 5,
}

public enum WasmofficeStatus : int
{
    Ok = 0,
    InvalidArg = 1,
    InvalidUtf8 = 2,
    BudgetExceeded = 3,
    ClosedContext = 4,
    NotFound = 5,
    Internal = 6,
    NotInitialized = 7,
}

public sealed class WasmofficeException : Exception
{
    public string Kind { get; }
    public string Code { get; }

    public WasmofficeException(string kind, string code, string message)
        : base($"[{kind}:{code}] {message}")
    {
        Kind = kind;
        Code = code;
    }

    internal static WasmofficeException FromStatus(WasmofficeStatus status, string message) => status switch
    {
        WasmofficeStatus.InvalidArg => new WasmofficeException("invalid-arg", "invalid-arg", message),
        WasmofficeStatus.InvalidUtf8 => new WasmofficeException("invalid-utf8", "invalid-utf8", message),
        WasmofficeStatus.BudgetExceeded => new WasmofficeException("budget", "limit-exceeded", message),
        WasmofficeStatus.ClosedContext => new WasmofficeException("closed", "closed-session", message),
        WasmofficeStatus.NotFound => new WasmofficeException("not-found", "not-found", message),
        WasmofficeStatus.NotInitialized => new WasmofficeException("library", "not-initialized", message),
        _ => new WasmofficeException("internal", "internal", message),
    };
}

[StructLayout(LayoutKind.Sequential)]
internal struct WasmofficeSlice
{
    public IntPtr Ptr;
    public nuint Len;
}

[StructLayout(LayoutKind.Sequential)]
internal struct WasmofficeOwnedBytes
{
    public IntPtr Data;
    public nuint Len;
}

internal sealed class WasmofficeContextHandle : SafeHandleZeroOrMinusOneIsInvalid
{
    private readonly WasmofficeNative.ContextFreeDelegate _freeFn;

    public WasmofficeContextHandle(IntPtr ptr, WasmofficeNative.ContextFreeDelegate freeFn)
        : base(ownsHandle: true)
    {
        _freeFn = freeFn;
        SetHandle(ptr);
    }

    protected override bool ReleaseHandle()
    {
        if (handle != IntPtr.Zero)
        {
            _freeFn(handle);
            handle = IntPtr.Zero;
        }
        return true;
    }
}

internal sealed class WasmofficeNative
{
    public const int ExpectedAbiVersion = 19;
    public const string ExpectedSdkVersion = "0.0.3";
    public const long InputByteBudget = 268_435_456L;

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate int AbiVersionDelegate();

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate IntPtr SdkVersionDelegate();

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate WasmofficeStatus InitDelegate();

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate WasmofficeStatus ContextNewDelegate(WasmofficeFormat format, out IntPtr outCtx);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate WasmofficeStatus ContextCloseDelegate(IntPtr ctx);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate void ContextFreeDelegate(IntPtr ctx);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate int ContextIsClosedDelegate(IntPtr ctx);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal unsafe delegate WasmofficeStatus AddFontDelegate(
        IntPtr ctx, byte* fontPtr, nuint fontLen, byte* idPtr, nuint idLen, out WasmofficeOwnedBytes outJson);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal unsafe delegate WasmofficeStatus CallDelegate(
        IntPtr ctx, byte* reqPtr, nuint reqLen, WasmofficeSlice* attachments, nuint attachmentCount,
        out WasmofficeOwnedBytes outJson);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate WasmofficeStatus TakeOutputDelegate(
        IntPtr ctx, int slot, out WasmofficeOwnedBytes outBytes, out int outFound);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate WasmofficeStatus LastErrorDelegate(IntPtr ctx, out IntPtr outPtr, out nuint outLen);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate void BytesFreeDelegate(ref WasmofficeOwnedBytes bytes);

    internal readonly AbiVersionDelegate AbiVersionFn;
    internal readonly SdkVersionDelegate SdkVersionFn;
    internal readonly InitDelegate InitFn;
    internal readonly ContextNewDelegate ContextNewFn;
    internal readonly ContextCloseDelegate ContextCloseFn;
    internal readonly ContextFreeDelegate ContextFreeFn;
    internal readonly ContextIsClosedDelegate ContextIsClosedFn;
    internal readonly AddFontDelegate AddFontFn;
    internal readonly CallDelegate CallFn;
    internal readonly TakeOutputDelegate TakeOutputFn;
    internal readonly LastErrorDelegate LastErrorFn;
    internal readonly BytesFreeDelegate BytesFreeFn;

    public int AbiVersion { get; }
    public string SdkVersion { get; }

    public WasmofficeNative(string libraryPath)
    {
        if (!File.Exists(libraryPath))
        {
            throw new WasmofficeException("library", "library-missing", $"Native library not found: {libraryPath}");
        }
        IntPtr lib = NativeLibrary.Load(libraryPath);
        AbiVersionFn = Load<AbiVersionDelegate>(lib, "wasmoffice_abi_version");
        SdkVersionFn = Load<SdkVersionDelegate>(lib, "wasmoffice_sdk_version");
        InitFn = Load<InitDelegate>(lib, "wasmoffice_init");
        ContextNewFn = Load<ContextNewDelegate>(lib, "wasmoffice_context_new");
        ContextCloseFn = Load<ContextCloseDelegate>(lib, "wasmoffice_context_close");
        ContextFreeFn = Load<ContextFreeDelegate>(lib, "wasmoffice_context_free");
        ContextIsClosedFn = Load<ContextIsClosedDelegate>(lib, "wasmoffice_context_is_closed");
        AddFontFn = Load<AddFontDelegate>(lib, "wasmoffice_add_font");
        CallFn = Load<CallDelegate>(lib, "wasmoffice_call");
        TakeOutputFn = Load<TakeOutputDelegate>(lib, "wasmoffice_take_output");
        LastErrorFn = Load<LastErrorDelegate>(lib, "wasmoffice_last_error");
        BytesFreeFn = Load<BytesFreeDelegate>(lib, "wasmoffice_bytes_free");

        WasmofficeStatus st = InitFn();
        if (st != WasmofficeStatus.Ok)
        {
            throw WasmofficeException.FromStatus(st, "wasmoffice_init failed");
        }
        AbiVersion = AbiVersionFn();
        if (AbiVersion != ExpectedAbiVersion)
        {
            throw new WasmofficeException("library", "abi-mismatch",
                $"ABI mismatch: expected {ExpectedAbiVersion}, got {AbiVersion}");
        }
        IntPtr verPtr = SdkVersionFn();
        SdkVersion = Marshal.PtrToStringUTF8(verPtr) ?? "";
        if (!string.Equals(SdkVersion, ExpectedSdkVersion, StringComparison.Ordinal))
        {
            throw new WasmofficeException("library", "sdk-version-mismatch",
                $"SDK version mismatch: expected {ExpectedSdkVersion}, got {SdkVersion}");
        }
    }

    private static T Load<T>(IntPtr lib, string symbol) where T : Delegate
    {
        IntPtr addr = NativeLibrary.GetExport(lib, symbol);
        return Marshal.GetDelegateForFunctionPointer<T>(addr);
    }
}
