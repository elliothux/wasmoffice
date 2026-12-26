defmodule WasmOffice.Session do
  @moduledoc "Isolated document session backed by a garbage-collected native context resource."
  alias WasmOffice.{Error, Native}

  @enforce_keys [:format, :ref]
  defstruct [:format, :ref]

  @type t :: %__MODULE__{format: atom(), ref: reference()}

  @spec closed?(t()) :: boolean()
  def closed?(%__MODULE__{ref: ref}), do: Native.context_is_closed(ref)

  @spec close(t()) :: :ok | {:error, Error.t()}
  def close(%__MODULE__{ref: ref}) do
    case Native.context_close(ref) do
      :ok -> :ok
      {:error, code, msg} -> {:error, %Error{kind: code, code: code, message: msg}}
    end
  end

  @spec add_font(t(), iodata(), String.t()) :: {:ok, String.t()} | {:error, Error.t()}
  def add_font(%__MODULE__{ref: ref}, font_bytes, identity) do
    case Native.add_font(ref, font_bytes, identity) do
      {:ok, json} -> {:ok, json}
      {:error, code, msg} -> {:error, %Error{kind: code, code: code, message: msg}}
    end
  end

  @spec call_json(t(), String.t() | map(), [iodata()]) :: {:ok, String.t()} | {:error, Error.t()}
  def call_json(%__MODULE__{ref: ref}, request, attachments \\ []) do
    payload = if is_binary(request), do: request, else: Jason.encode!(request)

    case Native.call(ref, payload, attachments) do
      {:ok, json} -> {:ok, json}
      {:error, code, msg} -> {:error, %Error{kind: code, code: code, message: msg}}
    end
  end

  @spec take_output(t(), non_neg_integer()) :: {:ok, binary() | nil} | {:error, Error.t()}
  def take_output(%__MODULE__{ref: ref}, slot) do
    case Native.take_output(ref, slot) do
      {:ok, data} -> {:ok, data}
      {:error, code, msg} -> {:error, %Error{kind: code, code: code, message: msg}}
    end
  end
end
