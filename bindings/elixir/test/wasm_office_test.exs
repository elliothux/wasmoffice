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

  test "serializes concurrent same-session calls, close race, and isolates errors" do
    {:ok, session} = WasmOffice.open_session(:docx)
    {:ok, other} = WasmOffice.open_session(:docx)

    try do
      tasks =
        for worker <- 1..16 do
          Task.async(fn ->
            for iter <- 1..20 do
              case rem(worker + iter, 4) do
                0 ->
                  {:ok, raw} = WasmOffice.Session.call_json(session, %{operation: "budget"})
                  decoded = Jason.decode!(raw)
                  assert decoded["ok"] == true

                1 ->
                  {:ok, raw} = WasmOffice.Session.call_json(session, %{operation: "unknownOp"})
                  decoded = Jason.decode!(raw)
                  assert decoded["ok"] == false

                2 ->
                  assert {:error, %WasmOffice.Error{code: :invalid_utf8}} =
                           WasmOffice.Session.call_json(session, <<0xFF, 0xFE>>)

                3 ->
                  assert {:ok, nil} = WasmOffice.Session.take_output(session, 999)
                  assert is_boolean(WasmOffice.Session.closed?(session))
              end
            end

            :ok
          end)
        end

      assert Enum.all?(Task.await_many(tasks, 30_000), &(&1 == :ok))

      # Error on `session` must never leak into `other`.
      assert {:error, %WasmOffice.Error{code: :invalid_utf8}} =
               WasmOffice.Session.call_json(session, <<0xFF, 0xFE>>)

      {:ok, other_budget} = WasmOffice.Session.call_json(other, %{operation: "budget"})
      assert Jason.decode!(other_budget)["ok"] == true

      # Concurrent calls racing with close must return only valid results or closed_session.
      closer =
        Task.async(fn ->
          Process.sleep(5)
          assert :ok = WasmOffice.Session.close(session)
          assert :ok = WasmOffice.Session.close(session)
        end)

      racers =
        for _ <- 1..8 do
          Task.async(fn ->
            for _ <- 1..30 do
              case WasmOffice.Session.call_json(session, %{operation: "budget"}) do
                {:ok, raw} -> assert Jason.decode!(raw)["ok"] == true
                {:error, %WasmOffice.Error{code: :closed_session}} -> :ok
              end
            end

            :ok
          end)
        end

      Task.await(closer, 30_000)
      assert Enum.all?(Task.await_many(racers, 30_000), &(&1 == :ok))
      assert WasmOffice.Session.closed?(session)
      assert {:error, %WasmOffice.Error{code: :closed_session}} =
               WasmOffice.Session.call_json(session, %{operation: "budget"})
    after
      _ = WasmOffice.Session.close(session)
      _ = WasmOffice.Session.close(other)
    end
  end
end
