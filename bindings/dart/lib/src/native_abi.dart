import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

const int kExpectedAbiVersion = 19;
const String kExpectedSdkVersion = '0.0.5';
const int kInputByteBudget = 268435456;

enum WasmOfficeFormat {
  inspect(0),
  docx(1),
  xlsx(2),
  pptx(3),
  pdf(4),
  importer(5);

  const WasmOfficeFormat(this.code);
  final int code;
}

class WasmOfficeException implements Exception {
  WasmOfficeException(this.kind, this.code, this.message);

  final String kind;
  final String code;
  final String message;

  static WasmOfficeException fromStatus(int status, String message) {
    return switch (status) {
      1 => WasmOfficeException('invalid-arg', 'invalid-arg', message),
      2 => WasmOfficeException('invalid-utf8', 'invalid-utf8', message),
      3 => WasmOfficeException('budget', 'limit-exceeded', message),
      4 => WasmOfficeException('closed', 'closed-session', message),
      5 => WasmOfficeException('not-found', 'not-found', message),
      7 => WasmOfficeException('library', 'not-initialized', message),
      _ => WasmOfficeException('internal', 'internal', message),
    };
  }

  @override
  String toString() => '[$kind:$code] $message';
}

final class WasmOfficeContext extends Opaque {}

final class WasmOfficeSlice extends Struct {
  external Pointer<Uint8> ptr;

  @Size()
  external int len;
}

final class WasmOfficeOwnedBytes extends Struct {
  external Pointer<Uint8> data;

  @Size()
  external int len;
}

typedef _AbiVersionC = Int32 Function();
typedef _AbiVersionDart = int Function();
typedef _SdkVersionC = Pointer<Uint8> Function();
typedef _SdkVersionDart = Pointer<Uint8> Function();
typedef _InitC = Int32 Function();
typedef _InitDart = int Function();
typedef _ContextNewC = Int32 Function(Int32, Pointer<Pointer<WasmOfficeContext>>);
typedef _ContextNewDart = int Function(int, Pointer<Pointer<WasmOfficeContext>>);
typedef _ContextCloseC = Int32 Function(Pointer<WasmOfficeContext>);
typedef _ContextCloseDart = int Function(Pointer<WasmOfficeContext>);
typedef _ContextIsClosedC = Int32 Function(Pointer<WasmOfficeContext>);
typedef _ContextIsClosedDart = int Function(Pointer<WasmOfficeContext>);
typedef _AddFontC = Int32 Function(
  Pointer<WasmOfficeContext>,
  Pointer<Uint8>,
  Size,
  Pointer<Uint8>,
  Size,
  Pointer<WasmOfficeOwnedBytes>,
);
typedef _AddFontDart = int Function(
  Pointer<WasmOfficeContext>,
  Pointer<Uint8>,
  int,
  Pointer<Uint8>,
  int,
  Pointer<WasmOfficeOwnedBytes>,
);
typedef _CallC = Int32 Function(
  Pointer<WasmOfficeContext>,
  Pointer<Uint8>,
  Size,
  Pointer<WasmOfficeSlice>,
  Size,
  Pointer<WasmOfficeOwnedBytes>,
);
typedef _CallDart = int Function(
  Pointer<WasmOfficeContext>,
  Pointer<Uint8>,
  int,
  Pointer<WasmOfficeSlice>,
  int,
  Pointer<WasmOfficeOwnedBytes>,
);
typedef _TakeOutputC = Int32 Function(
  Pointer<WasmOfficeContext>,
  Int32,
  Pointer<WasmOfficeOwnedBytes>,
  Pointer<Int32>,
);
typedef _TakeOutputDart = int Function(
  Pointer<WasmOfficeContext>,
  int,
  Pointer<WasmOfficeOwnedBytes>,
  Pointer<Int32>,
);
typedef _LastErrorC = Int32 Function(
  Pointer<WasmOfficeContext>,
  Pointer<Pointer<Uint8>>,
  Pointer<Size>,
);
typedef _LastErrorDart = int Function(
  Pointer<WasmOfficeContext>,
  Pointer<Pointer<Uint8>>,
  Pointer<Size>,
);
typedef _BytesFreeC = Void Function(Pointer<WasmOfficeOwnedBytes>);
typedef _BytesFreeDart = void Function(Pointer<WasmOfficeOwnedBytes>);
typedef _CallocC = Pointer<Void> Function(Size, Size);
typedef _CallocDart = Pointer<Void> Function(int, int);
typedef _FreeC = Void Function(Pointer<Void>);
typedef _FreeDart = void Function(Pointer<Void>);

class NativeBindings {
  NativeBindings(this.library)
      : abiVersion = library.lookupFunction<_AbiVersionC, _AbiVersionDart>('wasmoffice_abi_version'),
        sdkVersion = library.lookupFunction<_SdkVersionC, _SdkVersionDart>('wasmoffice_sdk_version'),
        init = library.lookupFunction<_InitC, _InitDart>('wasmoffice_init'),
        contextNew = library.lookupFunction<_ContextNewC, _ContextNewDart>('wasmoffice_context_new'),
        contextClose = library.lookupFunction<_ContextCloseC, _ContextCloseDart>('wasmoffice_context_close'),
        contextFreePtr = library.lookup<NativeFunction<Void Function(Pointer<Void>)>>('wasmoffice_context_free'),
        contextIsClosed =
            library.lookupFunction<_ContextIsClosedC, _ContextIsClosedDart>('wasmoffice_context_is_closed'),
        addFont = library.lookupFunction<_AddFontC, _AddFontDart>('wasmoffice_add_font'),
        call = library.lookupFunction<_CallC, _CallDart>('wasmoffice_call'),
        takeOutput = library.lookupFunction<_TakeOutputC, _TakeOutputDart>('wasmoffice_take_output'),
        lastError = library.lookupFunction<_LastErrorC, _LastErrorDart>('wasmoffice_last_error'),
        bytesFree = library.lookupFunction<_BytesFreeC, _BytesFreeDart>('wasmoffice_bytes_free') {
    final libc = Platform.isWindows ? DynamicLibrary.open('ucrtbase.dll') : DynamicLibrary.process();
    _calloc = libc.lookupFunction<_CallocC, _CallocDart>('calloc');
    _free = libc.lookupFunction<_FreeC, _FreeDart>('free');
    contextFree = contextFreePtr.asFunction<void Function(Pointer<Void>)>();
    contextFinalizer = NativeFinalizer(contextFreePtr);
  }

  final DynamicLibrary library;
  final _AbiVersionDart abiVersion;
  final _SdkVersionDart sdkVersion;
  final _InitDart init;
  final _ContextNewDart contextNew;
  final _ContextCloseDart contextClose;
  final Pointer<NativeFunction<Void Function(Pointer<Void>)>> contextFreePtr;
  late final void Function(Pointer<Void>) contextFree;
  late final NativeFinalizer contextFinalizer;
  final _ContextIsClosedDart contextIsClosed;
  final _AddFontDart addFont;
  final _CallDart call;
  final _TakeOutputDart takeOutput;
  final _LastErrorDart lastError;
  final _BytesFreeDart bytesFree;

  late final _CallocDart _calloc;
  late final _FreeDart _free;

  Pointer<T> calloc<T extends NativeType>(int count, int elementBytes) {
    final ptr = _calloc(count, elementBytes);
    if (ptr == nullptr) {
      throw WasmOfficeException('budget', 'oom', 'Native calloc failed');
    }
    return ptr.cast<T>();
  }

  void freeNative(Pointer<NativeType> ptr) {
    if (ptr != nullptr) {
      _free(ptr.cast<Void>());
    }
  }

  Pointer<Uint8> copyBytesToNative(Uint8List bytes) {
    if (bytes.isEmpty) {
      return nullptr;
    }
    final ptr = calloc<Uint8>(bytes.length, 1);
    ptr.asTypedList(bytes.length).setAll(0, bytes);
    return ptr;
  }

  String readCString(Pointer<Uint8> ptr) {
    if (ptr == nullptr) {
      return '';
    }
    var len = 0;
    while (ptr[len] != 0) {
      len++;
    }
    return utf8.decode(ptr.asTypedList(len), allowMalformed: true);
  }
}
