defmodule WasmOffice.Native do
  @moduledoc false
  @on_load :load_nif

  def load_nif do
    priv = :code.priv_dir(:wasmoffice)
    nif_path = :filename.join(priv, ~c"wasmoffice_nif")

    lib_name =
      case :os.type() do
        {:unix, :darwin} -> ~c"libwasmoffice_native.dylib"
        {:win32, _} -> ~c"wasmoffice_native.dll"
        _ -> ~c"libwasmoffice_native.so"
      end

    lib_path = :filename.join(priv, lib_name)
    :erlang.load_nif(nif_path, lib_path)
  end

  def abi_version, do: :erlang.nif_error(:nif_not_loaded)
  def sdk_version, do: :erlang.nif_error(:nif_not_loaded)
  def context_new(_format_code), do: :erlang.nif_error(:nif_not_loaded)
  def context_close(_ctx), do: :erlang.nif_error(:nif_not_loaded)
  def context_is_closed(_ctx), do: :erlang.nif_error(:nif_not_loaded)
  def add_font(_ctx, _font_bytes, _identity), do: :erlang.nif_error(:nif_not_loaded)
  def call(_ctx, _req_json, _attachments), do: :erlang.nif_error(:nif_not_loaded)
  def take_output(_ctx, _slot), do: :erlang.nif_error(:nif_not_loaded)
end
