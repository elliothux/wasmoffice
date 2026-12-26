# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "wasmoffice"

class WasmOfficeTest < Minitest::Test
  def test_engine_docx_and_importer_roundtrip
    engine = WasmOffice.load
    assert_equal WasmOffice::ABI_VERSION, engine.abi_version
    assert_equal WasmOffice::VERSION, engine.sdk_version

    closed_ref = nil
    engine.open_session(WasmOffice::Format::DOCX) do |session|
      closed_ref = session
      budget_resp = JSON.parse(session.call_json({ operation: "budget" }))
      assert_equal true, budget_resp["ok"]
      created = JSON.parse(session.call_json({ operation: "createDocx", budget: budget_resp["value"] }))
      assert_equal true, created["ok"]
      saved = JSON.parse(session.call_json({ operation: "saveDocx" }))
      assert_equal true, saved["ok"]
      bytes = session.take_output(0)
      refute_nil bytes
      assert_operator bytes.bytesize, :>, 4
      assert_equal "PK".b, bytes.byteslice(0, 2)
    end

    assert closed_ref.closed?
    err = assert_raises(WasmOffice::Error) { closed_ref.call_json({ operation: "extractDocxText" }) }
    assert_equal "closed", err.kind

    engine.open_session(WasmOffice::Format::IMPORTER) do |imp|
      resp = JSON.parse(imp.call_json({ operation: "importBytes", format: "rtf", bytes: 0 }, ['{\rtf1\ansi Hello Ruby}']))
      assert_equal true, resp["ok"]
      assert_equal "docx", resp.dig("value", "targetFormat")
      pkg = imp.take_output(0)
      refute_nil pkg
      assert_operator pkg.bytesize, :>, 4
    end
  end
end
