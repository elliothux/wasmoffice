import Foundation
import XCTest
@testable import WasmOffice

final class WasmOfficeTests: XCTestCase {
    func testRuntimeAndDocxImporterRoundTrip() throws {
        try WasmOfficeRuntime.initialize()
        let session = try WasmOfficeSession(format: .docx)
        let budget = try session.callJSON(#"{"operation":"budget"}"#)
        let budgetObj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(budget.utf8)) as? [String: Any]
        )
        XCTAssertEqual(budgetObj["ok"] as? Bool, true, budget)
        let budgetValue = try XCTUnwrap(budgetObj["value"])
        let createReqData = try JSONSerialization.data(
            withJSONObject: ["operation": "createDocx", "budget": budgetValue]
        )
        let createReq = try XCTUnwrap(String(data: createReqData, encoding: .utf8))
        let created = try session.callJSON(createReq)
        XCTAssertTrue(created.contains(#""ok":true"#), created)
        let saved = try session.callJSON(#"{"operation":"saveDocx"}"#)
        let savedObj = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(saved.utf8)) as? [String: Any]
        )
        XCTAssertEqual(savedObj["ok"] as? Bool, true, saved)
        let savedValue = try XCTUnwrap(savedObj["value"] as? [String: Any])
        let slot = try XCTUnwrap(savedValue["bytes"] as? Int)
        let docx = try XCTUnwrap(try session.takeOutput(slot: Int32(slot)))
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
