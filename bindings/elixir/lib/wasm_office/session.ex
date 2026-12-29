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

  @spec pending_envelope?(String.t() | map()) :: boolean()
  def pending_envelope?(response) when is_binary(response) do
    case Jason.decode(response) do
      {:ok, decoded} -> pending_envelope?(decoded)
      _ -> false
    end
  end

  def pending_envelope?(%{"ok" => false, "pending" => pending}) when is_map(pending), do: true
  def pending_envelope?(_), do: false

  @spec set_font_catalog(t(), String.t(), String.t(), String.t(), String.t() | nil) ::
          {:ok, String.t()} | {:error, Error.t()}
  def set_font_catalog(%__MODULE__{} = session, source_key, kind, manifest_json, trust \\ nil) do
    payload = %{
      "operation" => "setFontCatalog",
      "sourceKey" => source_key,
      "kind" => kind,
      "manifestJson" => manifest_json
    }

    payload =
      if is_binary(trust) and trust != "" do
        Map.put(payload, "trust", trust)
      else
        payload
      end

    call_json(session, payload)
  end

  @spec set_font_policy(t(), map()) :: {:ok, String.t()} | {:error, Error.t()}
  def set_font_policy(%__MODULE__{} = session, policy \\ %{}) when is_map(policy) do
    call_json(session, Map.put(policy, "operation", "setFontPolicy"))
  end

  @spec get_font_snapshot(t()) :: {:ok, String.t()} | {:error, Error.t()}
  def get_font_snapshot(%__MODULE__{} = session) do
    call_json(session, %{"operation" => "getFontSnapshot"})
  end

  @spec supply_font_resource(t(), integer(), integer(), String.t(), keyword()) ::
          {:ok, String.t()} | {:error, Error.t()}
  def supply_font_resource(%__MODULE__{} = session, operation_id, request_id, status, opts \\ []) do
    bytes = Keyword.get(opts, :bytes)
    reason = Keyword.get(opts, :reason)

    payload = %{
      "operation" => "supplyFontResource",
      "operationId" => operation_id,
      "requestId" => request_id,
      "status" => status
    }

    {payload, attachments} =
      if is_nil(bytes) do
        {payload, []}
      else
        {Map.put(payload, "bytes", 0), [bytes]}
      end

    payload =
      if is_binary(reason) and reason != "" do
        Map.put(payload, "reason", reason)
      else
        payload
      end

    call_json(session, payload, attachments)
  end

  @spec resume_font_operation(t(), integer()) :: {:ok, String.t()} | {:error, Error.t()}
  def resume_font_operation(%__MODULE__{} = session, operation_id) do
    call_json(session, %{"operation" => "resumeFontOperation", "operationId" => operation_id})
  end

  @spec cancel_font_operation(t(), integer()) :: {:ok, String.t()} | {:error, Error.t()}
  def cancel_font_operation(%__MODULE__{} = session, operation_id) do
    call_json(session, %{"operation" => "cancelFontOperation", "operationId" => operation_id})
  end

  @spec take_output(t(), non_neg_integer()) :: {:ok, binary() | nil} | {:error, Error.t()}
  def take_output(%__MODULE__{ref: ref}, slot) do
    case Native.take_output(ref, slot) do
      {:ok, data} -> {:ok, data}
      {:error, code, msg} -> {:error, %Error{kind: code, code: code, message: msg}}
    end
  end
end
