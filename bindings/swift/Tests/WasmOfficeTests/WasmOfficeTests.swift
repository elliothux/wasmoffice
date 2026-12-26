import XCTest
@testable import WasmOffice

final class WasmOfficeTests: XCTestCase {
    func testRuntimeAndDocxImporterRoundTrip() throws {
        try WasmOfficeRuntime.initialize()
        let session = try WasmOfficeSession(format: .docx)
        let budget = try session.callJSON(#"{"operation":"budget"}"#)
        XCTAssertTrue(budget.contains(#""ok":true"#), budget)
        let valueRange = try XCTUnwrap(budget.range(of: #""value":"#))
        let bVal = String(budget[valueRange.upperBound...].dropLast())
        let created = try session.callJSON(#"{"operation":"createDocx","budget":\#(bVal)}"#)
        XCTAssertTrue(created.contains(#""ok":true"#), created)
        let saved = try session.callJSON(#"{"operation":"saveDocx"}"#)
        XCTAssertTrue(saved.contains(#""ok":true"#), saved)
        let docx = try XCTUnwrap(try session.takeOutput(slot: 0))
        XCTAssertGreaterThan(docx.count, 4)
        XCTAssertEqual(docx[0], UInt8(ascii: "P"))
        XCTAssertEqual(docx[1], UInt8(ascii: "K"))
        session.close()
        XCTAssertTrue(session.isClosed)

        let imp = try WasmOfficeSession(format: .importer)
        let rtf = Data(#"{\rtf1\ansi Hello Swift}"#.utf8)
        let resp = try imp.callJSON(#"{"operation":"importBytes","format":"rtf","bytes":0}"#, attachments: [rtf])
        XCTAssertTrue(resp.contains(#""targetFormat":"docx""#), resp)
        let pkg = try XCTUnwrap(try imp.takeOutput(slot: 0))
        XCTAssertGreaterThan(pkg.count, 4)
        imp.close()
    }
}
