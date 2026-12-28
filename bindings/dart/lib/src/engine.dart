import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'native_abi.dart';

String _defaultLibraryName() {
  if (Platform.isMacOS) return 'libwasmoffice_native.dylib';
  if (Platform.isWindows) return 'wasmoffice_native.dll';
  return 'libwasmoffice_native.so';
}

/// Thread/isolate-local native engine handle enforcing ABI 20 and SDK version 0.0.5.
class WasmOfficeEngine {
  WasmOfficeEngine._(this._bindings, this.abiVersion, this.sdkVersion);

  final NativeBindings _bindings;
  final int abiVersion;
  final String sdkVersion;

  static WasmOfficeEngine open({String? libraryPath}) {
    final envPath = Platform.environment['WASMOFFICE_NATIVE_LIB'];
    final explicit = libraryPath ?? (envPath != null && envPath.isNotEmpty ? envPath : null);
    final DynamicLibrary dylib;
    if (explicit != null) {
      if (!File(explicit).existsSync()) {
        throw WasmOfficeException('library', 'library-missing', 'Native library not found: $explicit');
      }
      try {
        dylib = DynamicLibrary.open(explicit);
      } catch (err) {
        throw WasmOfficeException('library', 'library-load-failed', 'Failed to load $explicit: $err');
      }
    } else {
      final libName = _defaultLibraryName();
      try {
        dylib = DynamicLibrary.open(libName);
      } catch (err) {
        throw WasmOfficeException(
          'library',
          'library-missing',
          'Failed to load $libName. Ensure Native Assets hook ran or set WASMOFFICE_NATIVE_LIB: $err',
        );
      }
    }
    final bindings = NativeBindings(dylib);
    final st = bindings.init();
    if (st != 0) {
      throw WasmOfficeException.fromStatus(st, 'wasmoffice_init failed');
    }
    final abi = bindings.abiVersion();
    if (abi != kExpectedAbiVersion) {
      throw WasmOfficeException(
        'library',
        'abi-mismatch',
        'ABI mismatch: expected $kExpectedAbiVersion, got $abi',
      );
    }
    final sdk = bindings.readCString(bindings.sdkVersion());
    if (sdk != kExpectedSdkVersion) {
      throw WasmOfficeException(
        'library',
        'sdk-version-mismatch',
        'SDK version mismatch: expected $kExpectedSdkVersion, got $sdk',
      );
    }
    return WasmOfficeEngine._(bindings, abi, sdk);
  }

  WasmOfficeSession openSession(WasmOfficeFormat format) {
    final outCtx = _bindings.calloc<Pointer<WasmOfficeContext>>(1, sizeOf<Pointer<Void>>());
    try {
      final st = _bindings.contextNew(format.code, outCtx);
      if (st != 0) {
        throw WasmOfficeException.fromStatus(st, 'Failed to create ${format.name} context');
      }
      final ctx = outCtx.value;
      if (ctx == nullptr) {
        throw WasmOfficeException('internal', 'null-context', 'Native runtime returned null context');
      }
      return WasmOfficeSession._(_bindings, format, ctx);
    } finally {
      _bindings.freeNative(outCtx);
    }
  }

  /// Convenience helper that creates a session and opens document bytes in one step.
  WasmOfficeSession openBytes(WasmOfficeFormat format, Uint8List bytes, {String? password}) {
    final session = openSession(format);
    try {
      session.openBytes(bytes, password: password);
      return session;
    } catch (_) {
      session.dispose();
      rethrow;
    }
  }
}

/// Individual resource request entry inside an ABI 20 Pull `pending` envelope.
class FontPendingRequest {
  const FontPendingRequest({
    required this.requestId,
    required this.operationId,
    required this.sourceKey,
    required this.fileId,
    this.sfntKey,
    this.offset,
    this.length,
    required this.stage,
  });

  final int requestId;
  final int operationId;
  final String sourceKey;
  final String fileId;
  final String? sfntKey;
  final int? offset;
  final int? length;
  final String stage;

  factory FontPendingRequest.fromJson(Map<String, Object?> json) {
    final requestId = json['requestId'];
    final operationId = json['operationId'];
    final sourceKey = json['sourceKey'];
    final fileId = json['fileId'];
    final sfntKey = json['sfntKey'];
    final offset = json['offset'];
    final length = json['length'];
    final stage = json['stage'];
    if (requestId is! int ||
        operationId is! int ||
        sourceKey is! String ||
        fileId is! String ||
        (sfntKey != null && sfntKey is! String) ||
        (offset != null && (offset is! int || offset < 0)) ||
        (length != null && (length is! int || length < 0)) ||
        stage is! String) {
      throw WasmOfficeException('internal', 'invalid-pending-envelope', 'Invalid pending font request item');
    }
    return FontPendingRequest(
      requestId: requestId,
      operationId: operationId,
      sourceKey: sourceKey,
      fileId: fileId,
      sfntKey: sfntKey as String?,
      offset: offset as int?,
      length: length as int?,
      stage: stage,
    );
  }
}

/// ABI 20 Pull suspension payload returned as `{"ok":false,"pending":{...}}`.
class FontPendingEnvelope {
  const FontPendingEnvelope({
    required this.operationId,
    required this.commitPhase,
    required this.catalogEpoch,
    required this.requests,
  });

  final int operationId;
  final String commitPhase;
  final int catalogEpoch;
  final List<FontPendingRequest> requests;

  factory FontPendingEnvelope.fromJson(Map<String, Object?> json) {
    final operationId = json['operationId'];
    final commitPhase = json['commitPhase'];
    final catalogEpoch = json['catalogEpoch'];
    final rawReqs = json['requests'];
    if (operationId is! int ||
        (commitPhase != 'pre-commit' && commitPhase != 'post-commit-view') ||
        catalogEpoch is! int ||
        rawReqs is! List<Object?>) {
      throw WasmOfficeException('internal', 'invalid-pending-envelope', 'Invalid ABI 20 pending envelope');
    }
    final requests = <FontPendingRequest>[
      for (final item in rawReqs)
        if (item is Map<String, Object?>)
          FontPendingRequest.fromJson(item)
        else
          throw WasmOfficeException('internal', 'invalid-pending-envelope', 'Invalid pending font request entry'),
    ];
    return FontPendingEnvelope(
      operationId: operationId,
      commitPhase: commitPhase as String,
      catalogEpoch: catalogEpoch,
      requests: requests,
    );
  }
}

/// Exception thrown by [WasmOfficeSession.callJson] when the runtime pauses for Pull font resources.
class FontPendingException implements Exception {
  const FontPendingException(this.pending);

  final FontPendingEnvelope pending;

  @override
  String toString() =>
      '[font:pending] operation ${pending.operationId} paused in ${pending.commitPhase} (${pending.requests.length} requests)';
}

/// Isolated native document session implementing [Finalizable] with explicit [dispose].
class WasmOfficeSession implements Finalizable {
  WasmOfficeSession._(this._bindings, this.format, Pointer<WasmOfficeContext> ctx) : _ctx = ctx {
    _bindings.contextFinalizer.attach(this, ctx.cast<Void>(), detach: this);
  }

  final NativeBindings _bindings;
  final WasmOfficeFormat format;
  Pointer<WasmOfficeContext>? _ctx;

  bool get isClosed {
    final ctx = _ctx;
    if (ctx == null || ctx == nullptr) {
      return true;
    }
    return _bindings.contextIsClosed(ctx) != 0;
  }

  Pointer<WasmOfficeContext> _requireOpen() {
    final ctx = _ctx;
    if (ctx == null || ctx == nullptr || _bindings.contextIsClosed(ctx) != 0) {
      throw WasmOfficeException('closed', 'closed-session', 'Session is closed');
    }
    return ctx;
  }

  String _lastError(Pointer<WasmOfficeContext> ctx, String fallback) {
    final outPtr = _bindings.calloc<Pointer<Uint8>>(1, sizeOf<Pointer<Void>>());
    final outLen = _bindings.calloc<Size>(1, sizeOf<Size>());
    try {
      final st = _bindings.lastError(ctx, outPtr, outLen);
      if (st == 0 && outPtr.value != nullptr && outLen.value > 0) {
        return utf8.decode(outPtr.value.asTypedList(outLen.value), allowMalformed: true);
      }
      return fallback;
    } finally {
      _bindings.freeNative(outPtr);
      _bindings.freeNative(outLen);
    }
  }

  Uint8List _copyAndFreeOwned(Pointer<WasmOfficeOwnedBytes> owned) {
    try {
      final len = owned.ref.len;
      final data = owned.ref.data;
      if (data == nullptr || len == 0) {
        return Uint8List(0);
      }
      return Uint8List.fromList(data.asTypedList(len));
    } finally {
      _bindings.bytesFree(owned);
    }
  }

  final Map<String, ({int epoch, Object? value})> _domains = {};

  Object? _hydrateDomains(Object? value) {
    if (value is List<Object?>) {
      return value.map(_hydrateDomains).toList(growable: false);
    }
    if (value is Map<Object?, Object?>) {
      final name = value['_domain'];
      final epoch = value['epoch'];
      if (name is String && epoch is int) {
        if (value.containsKey('value')) {
          final hydrated = _hydrateDomains(value['value']);
          _domains[name] = (epoch: epoch, value: hydrated);
          return hydrated;
        }
        final base = value['base'];
        final length = value['length'];
        final changes = value['changes'];
        if (base is int && length is int && changes is List<Object?>) {
          final cached = _domains[name];
          if (cached != null && cached.epoch == base && cached.value is List<Object?>) {
            final nextItems = List<Object?>.from(cached.value! as List<Object?>);
            if (nextItems.length > length) {
              nextItems.removeRange(length, nextItems.length);
            } else if (nextItems.length < length) {
              nextItems.addAll(List<Object?>.filled(length - nextItems.length, null));
            }
            for (final change in changes) {
              if (change is List<Object?> && change.length == 2 && change[0] is int) {
                final idx = change[0]! as int;
                if (idx >= 0 && idx < nextItems.length) {
                  nextItems[idx] = change[1];
                }
              }
            }
            final hydrated = _hydrateDomains(nextItems);
            _domains[name] = (epoch: epoch, value: hydrated);
            return hydrated;
          }
        }
        final cached = _domains[name];
        if (cached != null && cached.epoch == epoch) {
          return cached.value;
        }
        return value;
      }
      return <String, Object?>{
        for (final entry in value.entries) '${entry.key}': _hydrateDomains(entry.value),
      };
    }
    return value;
  }

  Object? _parseEnvelope(Uint8List raw) {
    final decoded = jsonDecode(utf8.decode(raw));
    if (decoded is! Map<String, Object?>) {
      throw WasmOfficeException('internal', 'invalid-bridge-envelope', 'Bridge response is not an object');
    }
    if (decoded['ok'] == true) {
      return _hydrateDomains(decoded['value']);
    }
    final pending = decoded['pending'];
    if (decoded['ok'] == false && pending is Map<String, Object?>) {
      throw FontPendingException(FontPendingEnvelope.fromJson(pending));
    }
    final err = decoded['error'];
    if (err is Map<String, Object?>) {
      final code = err['code'] is String ? err['code']! as String : 'internal';
      final msg = err['message'] is String ? err['message']! as String : 'Bridge operation failed';
      return throw WasmOfficeException('input', code, msg);
    }
    throw WasmOfficeException('internal', 'invalid-bridge-envelope', 'Bridge response missing ok/error/pending');
  }

  /// Opens an in-memory document into this session using default format budgets.
  Map<String, Object?> openBytes(Uint8List bytes, {String? password}) {
    if (bytes.length > kInputByteBudget) {
      throw WasmOfficeException('budget', 'limit-exceeded', 'Input bytes exceed 256 MiB budget');
    }
    final Object? result;
    switch (format) {
      case WasmOfficeFormat.docx:
        final budget = callJson(const {'operation': 'budget'});
        final req = <String, Object?>{'operation': 'openDocx', 'bytes': 0, 'budget': budget};
        if (password != null) req['password'] = password;
        result = callJson(req, attachments: [bytes]);
      case WasmOfficeFormat.xlsx:
        final budget = callJson(const {'operation': 'budget'});
        final seed = Uint8List(32);
        for (var i = 0; i < seed.length; i++) {
          seed[i] = (i * 17 + 7) & 0xFF;
        }
        result = callJson(
          {'operation': 'openXlsx', 'bytes': 0, 'randomSeed': 1, 'budget': budget},
          attachments: [bytes, seed],
        );
      case WasmOfficeFormat.pptx:
        final budget = callJson(const {'operation': 'budget'});
        result = callJson(
          {'operation': 'openPptx', 'bytes': 0, 'budget': budget},
          attachments: [bytes],
        );
      case WasmOfficeFormat.pdf:
        final budget = callJson(const {'operation': 'defaultPdfBudget'});
        final req = <String, Object?>{'operation': 'openPdf', 'bytes': 0, 'budget': budget};
        if (password != null) req['password'] = password;
        result = callJson(req, attachments: [bytes]);
      case WasmOfficeFormat.inspect:
      case WasmOfficeFormat.importer:
        throw WasmOfficeException('invalid-arg', 'invalid-arg', 'Cannot call openBytes on ${format.name} session');
    }
    return result is Map<String, Object?> ? result : <String, Object?>{};
  }

  /// Registers a font payload and UTF-8 identity on this session.
  Map<String, Object?> addFont(Uint8List fontBytes, String identity) {
    if (identity.isEmpty) {
      throw WasmOfficeException('invalid-arg', 'invalid-arg', 'Font identity must be non-empty');
    }
    if (fontBytes.length > kInputByteBudget) {
      throw WasmOfficeException('budget', 'limit-exceeded', 'Font bytes exceed 256 MiB budget');
    }
    final ctx = _requireOpen();
    final idBytes = Uint8List.fromList(utf8.encode(identity));
    final fPtr = _bindings.copyBytesToNative(fontBytes);
    final idPtr = _bindings.copyBytesToNative(idBytes);
    final owned = _bindings.calloc<WasmOfficeOwnedBytes>(1, sizeOf<WasmOfficeOwnedBytes>());
    try {
      final st = _bindings.addFont(ctx, fPtr, fontBytes.length, idPtr, idBytes.length, owned);
      if (st != 0) {
        final msg = _lastError(ctx, 'wasmoffice_add_font failed');
        _bindings.bytesFree(owned);
        throw WasmOfficeException.fromStatus(st, msg);
      }
      final parsed = _parseEnvelope(_copyAndFreeOwned(owned));
      return parsed is Map<String, Object?> ? parsed : <String, Object?>{};
    } finally {
      _bindings.freeNative(fPtr);
      _bindings.freeNative(idPtr);
      _bindings.freeNative(owned);
    }
  }

  /// Executes a JSON bridge request with optional binary attachments copied into the runtime.
  Object? callJson(Map<String, Object?> request, {List<Uint8List> attachments = const []}) {
    final ctx = _requireOpen();
    var total = 0;
    for (final att in attachments) {
      if (att.length > kInputByteBudget - total) {
        throw WasmOfficeException('budget', 'limit-exceeded', 'Cumulative attachment bytes exceed 256 MiB budget');
      }
      total += att.length;
    }
    final reqBytes = Uint8List.fromList(utf8.encode(jsonEncode(request)));
    final reqPtr = _bindings.copyBytesToNative(reqBytes);
    final owned = _bindings.calloc<WasmOfficeOwnedBytes>(1, sizeOf<WasmOfficeOwnedBytes>());
    final allocated = <Pointer<NativeType>>[];
    final slices = attachments.isEmpty
        ? nullptr.cast<WasmOfficeSlice>()
        : _bindings.calloc<WasmOfficeSlice>(attachments.length, sizeOf<WasmOfficeSlice>());
    try {
      for (var i = 0; i < attachments.length; i++) {
        final att = attachments[i];
        final ptr = _bindings.copyBytesToNative(att);
        if (ptr != nullptr) allocated.add(ptr);
        slices[i]
          ..ptr = ptr
          ..len = att.length;
      }
      final st = _bindings.call(ctx, reqPtr, reqBytes.length, slices, attachments.length, owned);
      if (st != 0) {
        final msg = _lastError(ctx, 'wasmoffice_call failed');
        _bindings.bytesFree(owned);
        throw WasmOfficeException.fromStatus(st, msg);
      }
      return _parseEnvelope(_copyAndFreeOwned(owned));
    } finally {
      for (final ptr in allocated) {
        _bindings.freeNative(ptr);
      }
      if (slices != nullptr) _bindings.freeNative(slices);
      _bindings.freeNative(reqPtr);
      _bindings.freeNative(owned);
    }
  }

  /// Consumes output byte slot once and returns a Dart-owned [Uint8List] copy, or `null` if absent.
  Uint8List? takeOutput(int slot) {
    if (slot < 0) {
      throw WasmOfficeException('invalid-arg', 'invalid-arg', 'Negative output slot: $slot');
    }
    final ctx = _requireOpen();
    final owned = _bindings.calloc<WasmOfficeOwnedBytes>(1, sizeOf<WasmOfficeOwnedBytes>());
    final found = _bindings.calloc<Int32>(1, sizeOf<Int32>());
    try {
      final st = _bindings.takeOutput(ctx, slot, owned, found);
      if (st != 0) {
        final msg = _lastError(ctx, 'wasmoffice_take_output failed');
        _bindings.bytesFree(owned);
        throw WasmOfficeException.fromStatus(st, msg);
      }
      final data = _copyAndFreeOwned(owned);
      return found.value != 0 ? data : null;
    } finally {
      _bindings.freeNative(owned);
      _bindings.freeNative(found);
    }
  }

  /// Registers a v1 `fonts.manifest.json` catalog source on this session.
  Object? setFontCatalog({
    required String sourceKey,
    required String kind,
    required String manifestJson,
    String? trust,
  }) {
    final req = <String, Object?>{
      'operation': 'setFontCatalog',
      'sourceKey': sourceKey,
      'kind': kind,
      'manifestJson': manifestJson,
    };
    if (trust != null && trust.isNotEmpty) req['trust'] = trust;
    return callJson(req);
  }

  /// Updates font resolution policy and optional elastic budget overrides.
  Object? setFontPolicy(Map<String, Object?> policy) {
    return callJson(<String, Object?>{
      ...policy,
      'operation': 'setFontPolicy',
    });
  }

  /// Returns the current font catalog and residency snapshot.
  Object? getFontSnapshot() => callJson(const {'operation': 'getFontSnapshot'});

  /// Supplies fetched bytes or an `"unavailable"` status for a pending Pull request.
  Object? supplyFontResource({
    required int operationId,
    required int requestId,
    required String status,
    Uint8List? bytes,
    String? reason,
  }) {
    final req = <String, Object?>{
      'operation': 'supplyFontResource',
      'operationId': operationId,
      'requestId': requestId,
      'status': status,
    };
    final attachments = <Uint8List>[];
    if (bytes != null) {
      req['bytes'] = 0;
      attachments.add(bytes);
    }
    if (reason != null && reason.isNotEmpty) req['reason'] = reason;
    return callJson(req, attachments: attachments);
  }

  /// Resumes a suspended Pull operation. Returns a [FontPendingEnvelope] when another round is required.
  Object? resumeFontOperation(int operationId) {
    try {
      return callJson({'operation': 'resumeFontOperation', 'operationId': operationId});
    } on FontPendingException catch (e) {
      return e.pending;
    }
  }

  /// Cancels an active Pull operation on this session.
  Object? cancelFontOperation(int operationId) {
    return callJson({'operation': 'cancelFontOperation', 'operationId': operationId});
  }

  /// Deterministically closes and frees the native context and detaches its [NativeFinalizer].
  void dispose() {
    final ctx = _ctx;
    if (ctx == null) {
      return;
    }
    _ctx = null;
    _bindings.contextFinalizer.detach(this);
    if (ctx != nullptr) {
      _bindings.contextClose(ctx);
      _bindings.contextFree(ctx.cast<Void>());
    }
  }
}
