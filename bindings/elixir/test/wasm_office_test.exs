defmodule WasmOfficeTest do
  use ExUnit.Case

  test "opens engine, round-trips DOCX and RTF importer" do
    assert WasmOffice.abi_version() == 19
    assert WasmOffice.sdk_version() == "0.0.5"

    closed_ref =
      WasmOffice.with_session(:docx, fn session ->
        {:ok, budget_raw} = WasmOffice.Session.call_json(session, %{operation: "budget"})
        budget = Jason.decode!(budget_raw)
        assert budget["ok"] == true

        {:ok, create_raw} =
          WasmOffice.Session.call_json(session, %{
            operation: "createDocx",
            budget: budget["value"]
          })

        assert Jason.decode!(create_raw)["ok"] == true
        {:ok, save_raw} = WasmOffice.Session.call_json(session, %{operation: "saveDocx"})
        assert Jason.decode!(save_raw)["ok"] == true
        {:ok, docx} = WasmOffice.Session.take_output(session, 0)
        assert is_binary(docx) and byte_size(docx) > 4
        assert binary_part(docx, 0, 2) == "PK"
        session
      end)

    assert WasmOffice.Session.closed?(closed_ref)

    assert {:error, %WasmOffice.Error{code: :closed_session}} =
             WasmOffice.Session.call_json(closed_ref, %{operation: "extractDocxText"})

    WasmOffice.with_session(:importer, fn imp ->
      {:ok, resp_raw} =
        WasmOffice.Session.call_json(
          imp,
          %{operation: "importBytes", format: "rtf", bytes: 0},
          [~S({\rtf1\ansi Hello Elixir})]
        )

      resp = Jason.decode!(resp_raw)
      assert resp["ok"] == true
      assert get_in(resp, ["value", "targetFormat"]) == "docx"
      {:ok, pkg} = WasmOffice.Session.take_output(imp, 0)
      assert is_binary(pkg) and byte_size(pkg) > 4
    end)
  end
end
