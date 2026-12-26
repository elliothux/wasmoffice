defmodule WasmOffice.Error do
  @moduledoc "Structured error returned by WasmOffice native operations."
  defexception [:kind, :code, :message]

  @type t :: %__MODULE__{
          kind: atom() | String.t(),
          code: atom() | String.t(),
          message: String.t()
        }

  @impl true
  def message(%__MODULE__{kind: kind, code: code, message: msg}) do
    "[#{kind}:#{code}] #{msg}"
  end
end
