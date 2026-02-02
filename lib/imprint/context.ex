defmodule Imprint.Context do
  @moduledoc """
  Trace context for propagation between spans and services.

  The context carries the trace_id and current span_id, enabling:
  - Child spans to inherit the same trace_id
  - Distributed tracing across service boundaries via W3C traceparent header
  """

  defstruct [:trace_id, :span_id]

  @type t :: %__MODULE__{
          trace_id: String.t(),
          span_id: String.t()
        }

  @doc """
  Creates a context from a W3C traceparent header.

  ## Examples

      ctx = Imprint.Context.from_traceparent("00-abc...-def...-01")
  """
  def from_traceparent(header) when is_binary(header) do
    case String.split(header, "-") do
      ["00", trace_id, span_id, _flags]
      when byte_size(trace_id) == 32 and byte_size(span_id) == 16 ->
        %__MODULE__{trace_id: trace_id, span_id: span_id}

      _ ->
        nil
    end
  end

  def from_traceparent(_), do: nil

  @doc """
  Converts context to W3C traceparent header value.

  ## Examples

      header = Imprint.Context.to_traceparent(ctx)
      # => "00-abc...-def...-01"
  """
  def to_traceparent(%__MODULE__{trace_id: trace_id, span_id: span_id}) do
    "00-#{trace_id}-#{span_id}-01"
  end
end
