# wasmoffice (Elixir)

Elixir bindings for the WasmOffice native C ABI (ABI 20) using a thin dirty-CPU C NIF (`ERL_NIF_DIRTY_CPU_BOUND`) and garbage-collected native context resources.

Requires Elixir `>= 1.16` and Erlang/OTP `26+` (CI uses OTP `27+`).

## Usage

```elixir
WasmOffice.with_session(:docx, fn session ->
  {:ok, budget_json} = WasmOffice.Session.call_json(session, %{operation: "budget"})
  budget = Jason.decode!(budget_json)["value"]
  {:ok, _} = WasmOffice.Session.call_json(session, %{operation: "createDocx", budget: budget})
  {:ok, _} = WasmOffice.Session.call_json(session, %{operation: "saveDocx"})
  {:ok, docx_bytes} = WasmOffice.Session.take_output(session, 0)
  docx_bytes
end)
```
