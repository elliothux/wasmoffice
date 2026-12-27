defmodule WasmOffice do
  @moduledoc "Elixir dirty-CPU NIF SDK for the WasmOffice native C ABI (ABI 19)."
  alias WasmOffice.{Error, Native, Session}

  @expected_sdk_version "0.0.5"
  @expected_abi_version 19

  @formats %{
    inspect: 0,
    docx: 1,
    xlsx: 2,
    pptx: 3,
    pdf: 4,
    importer: 5
  }

  @spec abi_version() :: integer()
  def abi_version do
    ver = Native.abi_version()

    if ver != @expected_abi_version do
      raise Error,
        kind: :library,
        code: :abi_mismatch,
        message: "ABI mismatch: expected #{@expected_abi_version}, got #{ver}"
    end

    ver
  end

  @spec sdk_version() :: String.t()
  def sdk_version do
    ver = Native.sdk_version()

    if ver != @expected_sdk_version do
      raise Error,
        kind: :library,
        code: :sdk_version_mismatch,
        message: "SDK version mismatch: expected #{@expected_sdk_version}, got #{ver}"
    end

    ver
  end

  @spec open_session(atom()) :: {:ok, Session.t()} | {:error, Error.t()}
  def open_session(format) when is_map_key(@formats, format) do
    _ = abi_version()
    _ = sdk_version()

    case Native.context_new(Map.fetch!(@formats, format)) do
      {:ok, ref} -> {:ok, %Session{format: format, ref: ref}}
      {:error, code, msg} -> {:error, %Error{kind: code, code: code, message: msg}}
    end
  end

  @spec with_session(atom(), (Session.t() -> result)) :: result when result: var
  def with_session(format, fun) when is_function(fun, 1) do
    case open_session(format) do
      {:ok, session} ->
        try do
          fun.(session)
        after
          Session.close(session)
        end

      {:error, err} ->
        raise err
    end
  end
end
