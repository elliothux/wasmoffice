import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../lib/wasmoffice.dart';

void _expect(bool condition, String message) {
  if (!condition) {
    throw StateError('Assertion failed: $message');
  }
}

void main() {
  final libPath = Platform.environment['WASMOFFICE_NATIVE_LIB'];
  if (libPath == null || libPath.isEmpty) {
    throw StateError('Set WASMOFFICE_NATIVE_LIB before running Dart FFI smoke test');
  }

  final engine = WasmofficeEngine.open(libraryPath: libPath);
  _expect(engine.abiVersion == kExpectedAbiVersion, 'abiVersion == 19');
  _expect(engine.sdkVersion == kExpectedSdkVersion, 'sdkVersion == 0.0.4');

  // Create DOCX, save, reopen via engine.openBytes, dispose, verify closed rejection.
  final doc = engine.openSession(WasmofficeFormat.docx);
  Uint8List docxBytes;
  try {
    final budget = doc.callJson(const {'operation': 'budget'});
    doc.callJson({'operation': 'createDocx', 'budget': budget});
    doc.callJson(const {'operation': 'saveDocx'});
    final out = doc.takeOutput(0);
    _expect(out != null && out.length >= 4 && out[0] == 0x50 && out[1] == 0x4B, 'valid DOCX ZIP bytes');
    docxBytes = out!;
  } finally {
    doc.dispose();
  }
  doc.dispose(); // idempotent
  _expect(doc.isClosed, 'session closed after dispose');

  var threwClosed = false;
  try {
    doc.callJson(const {'operation': 'extractDocxText'});
  } on WasmofficeException catch (err) {
    threwClosed = err.kind == 'closed';
  }
  _expect(threwClosed, 'closed session rejects further calls');

  final reopened = engine.openBytes(WasmofficeFormat.docx, docxBytes);
  try {
    final txt = reopened.callJson(const {'operation': 'extractDocxText'});
    _expect(txt is Map<String, Object?>, 'extractDocxText returned object');
  } finally {
    reopened.dispose();
  }

  // Importer RTF -> DOCX
  final imp = engine.openSession(WasmofficeFormat.importer);
  try {
    final rtf = Uint8List.fromList(utf8.encode(r'{\rtf1\ansi Hello Dart FFI}'));
    final res = imp.callJson(const {'operation': 'importBytes', 'format': 'rtf', 'bytes': 0}, attachments: [rtf]);
    final pkg = imp.takeOutput(0);
    _expect(res is Map<String, Object?> && res['targetFormat'] == 'docx', 'importer targetFormat == docx');
    _expect(pkg != null && pkg.length >= 4, 'importer returned package bytes');
  } finally {
    imp.dispose();
  }

  stdout.writeln('DART_FFI_SMOKE_OK abi=${engine.abiVersion} sdk=${engine.sdkVersion}');
}
