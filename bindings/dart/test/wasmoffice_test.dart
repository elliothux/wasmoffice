import 'dart:convert';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:wasmoffice/wasmoffice.dart';

void main() {
  test('opens engine, round-trips DOCX and importer', () {
    final engine = WasmOfficeEngine.open();
    expect(engine.abiVersion, kExpectedAbiVersion);
    expect(engine.sdkVersion, kExpectedSdkVersion);

    final session = engine.openSession(WasmOfficeFormat.docx);
    final budget = session.callJson(const {'operation': 'budget'});
    expect(budget, isA<Map<String, Object?>>());
    session.callJson({'operation': 'createDocx', 'budget': budget});
    final saved = session.callJson(const {'operation': 'saveDocx'});
    expect(saved, isA<Map<String, Object?>>());
    final docx = session.takeOutput(0);
    expect(docx, isNotNull);
    expect(docx!.length, greaterThan(4));
    expect(docx[0], 0x50);
    expect(docx[1], 0x4B);
    session.dispose();
    expect(session.isClosed, isTrue);

    final imp = engine.openSession(WasmOfficeFormat.importer);
    final rtf = Uint8List.fromList(utf8.encode(r'{\rtf1\ansi Hello Dart}'));
    final resp = imp.callJson(
      const {'operation': 'importBytes', 'format': 'rtf', 'bytes': 0},
      attachments: [rtf],
    );
    expect(resp, isA<Map<String, Object?>>());
    expect((resp! as Map<String, Object?>)['targetFormat'], 'docx');
    expect(imp.takeOutput(0)?.length ?? 0, greaterThan(4));
    imp.dispose();
  });
}
