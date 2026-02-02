defmodule Imprint.Span do
  @moduledoc """
  Represents a single operation within a trace.

  A span tracks:
  - When the operation started and how long it took
  - Parent/child relationships to other spans
  - Attributes (key-value metadata)
  - Errors and status codes
  """

  defstruct [
    :trace_id,
    :span_id,
    :parent_id,
    :namespace,
    :name,
    :kind,
    :start_time,
    :duration_ns,
    :status_code,
    :error_data,
    attributes: %{}
  ]

  @type t :: %__MODULE__{
          trace_id: String.t(),
          span_id: String.t(),
          parent_id: String.t() | nil,
          namespace: String.t(),
          name: String.t(),
          kind: String.t(),
          start_time: DateTime.t(),
          duration_ns: non_neg_integer() | nil,
          status_code: non_neg_integer() | nil,
          error_data: String.t() | nil,
          attributes: map()
        }
end

defimpl Jason.Encoder, for: Imprint.Span do
  def encode(span, opts) do
    map = %{
      trace_id: span.trace_id,
      span_id: span.span_id,
      parent_id: span.parent_id,
      namespace: span.namespace,
      name: span.name,
      kind: span.kind,
      start_time: DateTime.to_iso8601(span.start_time),
      duration_ns: span.duration_ns || 0,
      status_code: span.status_code || 0,
      error_data: span.error_data,
      attributes: span.attributes
    }

    # Remove nil values
    map =
      map
      |> Enum.reject(fn {_k, v} -> is_nil(v) end)
      |> Map.new()

    Jason.Encode.map(map, opts)
  end
end
