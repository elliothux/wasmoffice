using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace WasmOffice;

public enum WasmOfficeFormat : int
{
    Inspect = 0,
    Docx = 1,
    Xlsx = 2,
    Pptx = 3,
    Pdf = 4,
    Importer = 5,
}

public enum WasmOfficeStatus : int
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

public sealed class WasmOfficeException : Exception
{
    public string Kind { get; }
    public string Code { get; }

    public WasmOfficeException(string kind, string code, string message)
        : base($"[{kind}:{code}] {message}")
    {
        Kind = kind;
        Code = code;
    }

    internal static WasmOfficeException FromStatus(WasmOfficeStatus status, string message) => status switch
    {
        WasmOfficeStatus.InvalidArg => new WasmOfficeException("invalid-arg", "invalid-arg", message),
        WasmOfficeStatus.InvalidUtf8 => new WasmOfficeException("invalid-utf8", "invalid-utf8", message),
        WasmOfficeStatus.BudgetExceeded => new WasmOfficeException("budget", "limit-exceeded", message),
        WasmOfficeStatus.ClosedContext => new WasmOfficeException("closed", "closed-session", message),
        WasmOfficeStatus.NotFound => new WasmOfficeException("not-found", "not-found", message),
        WasmOfficeStatus.NotInitialized => new WasmOfficeException("library", "not-initialized", message),
        _ => new WasmOfficeException("internal", "internal", message),
    };
}

[StructLayout(LayoutKind.Sequential)]
internal struct WasmOfficeSlice
{
    public IntPtr Ptr;
    public nuint Len;
}

[StructLayout(LayoutKind.Sequential)]
internal struct WasmOfficeOwnedBytes
{
    public IntPtr Data;
    public nuint Len;
}

internal sealed class WasmOfficeContextHandle : SafeHandleZeroOrMinusOneIsInvalid
{
    private readonly WasmOfficeNative.ContextFreeDelegate _freeFn;

    public WasmOfficeContextHandle(IntPtr ptr, WasmOfficeNative.ContextFreeDelegate freeFn)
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

internal sealed class WasmOfficeNative
{
    public const int ExpectedAbiVersion = 19;
    public const string ExpectedSdkVersion = "0.0.5";
    public const long InputByteBudget = 268_435_456L;

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate int AbiVersionDelegate();

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate IntPtr SdkVersionDelegate();

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate WasmOfficeStatus InitDelegate();

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate WasmOfficeStatus ContextNewDelegate(WasmOfficeFormat format, out IntPtr outCtx);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate WasmOfficeStatus ContextCloseDelegate(IntPtr ctx);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate void ContextFreeDelegate(IntPtr ctx);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate int ContextIsClosedDelegate(IntPtr ctx);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal unsafe delegate WasmOfficeStatus AddFontDelegate(
        IntPtr ctx, byte* fontPtr, nuint fontLen, byte* idPtr, nuint idLen, out WasmOfficeOwnedBytes outJson);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal unsafe delegate WasmOfficeStatus CallDelegate(
        IntPtr ctx, byte* reqPtr, nuint reqLen, WasmOfficeSlice* attachments, nuint attachmentCount,
        out WasmOfficeOwnedBytes outJson);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate WasmOfficeStatus TakeOutputDelegate(
        IntPtr ctx, int slot, out WasmOfficeOwnedBytes outBytes, out int outFound);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate WasmOfficeStatus LastErrorDelegate(IntPtr ctx, out IntPtr outPtr, out nuint outLen);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate void BytesFreeDelegate(ref WasmOfficeOwnedBytes bytes);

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

    public WasmOfficeNative(string libraryPath)
        : this(LoadExplicit(libraryPath))
    {
    }

    public static WasmOfficeNative LoadDefault()
    {
        string? env = Environment.GetEnvironmentVariable("WASMOFFICE_NATIVE_LIB");
        if (!string.IsNullOrWhiteSpace(env))
        {
            return new WasmOfficeNative(env);
        }

        if (NativeLibrary.TryLoad(
                "wasmoffice_native",
                typeof(WasmOfficeNative).Assembly,
                DllImportSearchPath.AssemblyDirectory | DllImportSearchPath.SafeDirectories,
                out IntPtr loaded))
        {
            return new WasmOfficeNative(loaded);
        }

        (string rid, string libName) = CurrentRidAndLib();
        string bundled = Path.Combine(AppContext.BaseDirectory, "runtimes", rid, "native", libName);
        if (File.Exists(bundled))
        {
            return new WasmOfficeNative(bundled);
        }

        throw new WasmOfficeException(
            "library",
            "library-missing",
            $"Could not locate {libName} (checked WASMOFFICE_NATIVE_LIB, assembly directory, and {bundled}). Install WasmOffice.Native.{rid} or set WASMOFFICE_NATIVE_LIB.");
    }

    private static IntPtr LoadExplicit(string libraryPath)
    {
        if (!File.Exists(libraryPath))
        {
            throw new WasmOfficeException("library", "library-missing", $"Native library not found: {libraryPath}");
        }
        return NativeLibrary.Load(libraryPath);
    }

    private static (string Rid, string LibName) CurrentRidAndLib()
    {
        string arch = RuntimeInformation.ProcessArchitecture switch
        {
            Architecture.Arm64 => "arm64",
            _ => "x64",
        };
        if (OperatingSystem.IsWindows()) return ($"win-{arch}", "wasmoffice_native.dll");
        if (OperatingSystem.IsMacOS()) return ($"osx-{arch}", "libwasmoffice_native.dylib");
        return ($"linux-{arch}", "libwasmoffice_native.so");
    }

    private WasmOfficeNative(IntPtr lib)
    {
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

        WasmOfficeStatus st = InitFn();
        if (st != WasmOfficeStatus.Ok)
        {
            throw WasmOfficeException.FromStatus(st, "wasmoffice_init failed");
        }
        AbiVersion = AbiVersionFn();
        if (AbiVersion != ExpectedAbiVersion)
        {
            throw new WasmOfficeException("library", "abi-mismatch",
                $"ABI mismatch: expected {ExpectedAbiVersion}, got {AbiVersion}");
        }
        IntPtr verPtr = SdkVersionFn();
        SdkVersion = Marshal.PtrToStringUTF8(verPtr) ?? "";
        if (!string.Equals(SdkVersion, ExpectedSdkVersion, StringComparison.Ordinal))
        {
            throw new WasmOfficeException("library", "sdk-version-mismatch",
                $"SDK version mismatch: expected {ExpectedSdkVersion}, got {SdkVersion}");
        }
    }

    private static T Load<T>(IntPtr lib, string symbol) where T : Delegate
    {
        IntPtr addr = NativeLibrary.GetExport(lib, symbol);
        return Marshal.GetDelegateForFunctionPointer<T>(addr);
    }
}
