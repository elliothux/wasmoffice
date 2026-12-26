import 'dart:typed_data';

import 'package:wasmoffice/wasmoffice.dart';

import 'geometry.dart';
import 'session_isolate.dart';

/// Real native backend backed by `bindings/dart` (`WasmofficeEngine` /
/// `WasmofficeSession`) strictly confined to the background [Isolate].
class WasmofficeNativeBackend implements IsolateSessionBackend {
  WasmofficeNativeBackend({this.libraryPath});

  final String? libraryPath;
  WasmofficeEngine? _engine;
  WasmofficeSession? _session;
  WasmofficeFormat? _format;
  int _revision = 0;

  @override
  int get revision => _revision;

  WasmofficeEngine _ensureEngine() =>
      _engine ??= WasmofficeEngine.open(libraryPath: libraryPath);

  WasmofficeSession _requireSession() {
    final s = _session;
    if (s == null || s.isClosed) {
      throw StateError('No active native document session');
    }
    return s;
  }

  static WasmofficeFormat _parseFormat(String format) {
    switch (format.toLowerCase()) {
      case 'docx':
        return WasmofficeFormat.docx;
      case 'xlsx':
        return WasmofficeFormat.xlsx;
      case 'pptx':
        return WasmofficeFormat.pptx;
      case 'pdf':
        return WasmofficeFormat.pdf;
      default:
        throw ArgumentError.value(format, 'format', 'Unsupported format');
    }
  }

  @override
  Future<Map<String, Object?>> openDocument(
    String format,
    Uint8List bytes,
  ) async {
    _session?.dispose();
    final fmt = _parseFormat(format);
    final engine = _ensureEngine();
    final session = engine.openSession(fmt);
    try {
      final meta = session.openBytes(bytes);
      _session = session;
      _format = fmt;
      _revision = (meta['revision'] as int?) ?? 0;
      return meta;
    } catch (_) {
      session.dispose();
      rethrow;
    }
  }

  @override
  Future<List<RawRenderedTile>> renderPageTiles({
    required int page,
    required double scale,
    required int tileSize,
    required bool Function() isCancelled,
  }) async {
    // The C ABI in `bindings/dart` exposes core scene/edit/save operations,
    // not a CPU rasterizer. Production Flutter hosts should bind a raster
    // plugin (`wasmoffice-raster`) or decode ODC2 scenes natively.
    throw UnsupportedError(
      'Direct RGBA tile rasterization is not exposed by bindings/dart C ABI yet; '
      'use a native raster bridge over render*Target scene output.',
    );
  }

  @override
  Future<PageGeometrySnapshot> queryPageGeometry(int page) async {
    final session = _requireSession();
    final fmt = _format;
    final Map<String, Object?> req;
    switch (fmt) {
      case WasmofficeFormat.pdf:
        req = <String, Object?>{
          'operation': 'pdfPageGeometryIndex',
          'revision': _revision,
          'page': page,
        };
      case WasmofficeFormat.docx:
        req = <String, Object?>{
          'operation': 'docxPageGeometryIndex',
          'revision': _revision,
          'layoutId': 0,
          'page': page,
        };
      case WasmofficeFormat.pptx:
        req = <String, Object?>{
          'operation': 'pptxPageGeometryIndex',
          'revision': _revision,
          'page': page,
        };
      case WasmofficeFormat.xlsx:
        req = <String, Object?>{
          'operation': 'xlsxPageGeometryIndex',
          'revision': _revision,
          'page': page,
        };
      default:
        throw StateError('Format $fmt has no page geometry index');
    }
    final raw = session.callJson(req);
    if (raw is! Map<String, Object?>) {
      throw StateError('Unexpected geometry payload: $raw');
    }
    return PageGeometrySnapshot.fromWire(<String, Object?>{
      'revision': (raw['revision'] as int?) ?? _revision,
      'layoutId': (raw['layoutId'] as int?) ?? 0,
      'page': (raw['page'] as int?) ?? page,
      'width': (raw['width'] as num?) ?? 0,
      'height': (raw['height'] as num?) ?? 0,
      'objects': (raw['objects'] as List<Object?>?) ?? const <Object?>[],
      'carets': const <Object?>[],
    });
  }

  @override
  Future<Map<String, Object?>> callJson(Map<String, Object?> request) async {
    final session = _requireSession();
    final result = session.callJson(request);
    if (result is Map<String, Object?>) {
      final rev = result['revision'];
      if (rev is int) {
        _revision = rev;
      }
      return result;
    }
    return <String, Object?>{'value': result};
  }

  @override
  Future<Uint8List> saveBytes(int revision) async {
    final session = _requireSession();
    final fmt = _format;
    final Map<String, Object?> req;
    switch (fmt) {
      case WasmofficeFormat.docx:
        req = const <String, Object?>{'operation': 'saveDocx'};
      case WasmofficeFormat.xlsx:
        req = const <String, Object?>{'operation': 'saveXlsx'};
      case WasmofficeFormat.pptx:
        req = <String, Object?>{'operation': 'savePptx', 'revision': revision};
      case WasmofficeFormat.pdf:
        req = <String, Object?>{'operation': 'savePdf', 'revision': revision};
      default:
        throw StateError('Cannot save session of format $fmt');
    }
    final reply = session.callJson(req);
    if (reply is! Map<String, Object?>) {
      throw StateError('Save response was not an object');
    }
    final slot = reply['bytes'];
    if (slot is! int) {
      throw StateError('Save response missing output slot "bytes"');
    }
    final bytes = session.takeOutput(slot);
    if (bytes == null) {
      throw StateError('Save output slot $slot was empty');
    }
    return bytes;
  }

  @override
  void dispose() {
    _session?.dispose();
    _session = null;
    _format = null;
    _engine = null;
  }
}
