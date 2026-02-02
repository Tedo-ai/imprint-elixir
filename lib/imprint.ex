defmodule Imprint do
  @moduledoc """
  Distributed tracing SDK for Elixir applications.

  ## Configuration

  Configure Imprint in your `config.exs`:

      config :imprint,
        api_key: System.get_env("IMPRINT_API_KEY"),
        service_name: "my-service",
        ingest_url: "https://ingest.imprint.cloud/v1/spans"

  ## Usage

  ### Basic Tracing

      # Start a span
      span = Imprint.start_span("process_order")

      # Do work...

      # End the span
      Imprint.end_span(span)

  ### With Context

      # Start a root span
      {ctx, span} = Imprint.start_span_with_context("http_request")

      # Child span inherits trace_id
      {_ctx, child_span} = Imprint.start_span_with_context("database_query", ctx)
      Imprint.end_span(child_span)

      Imprint.end_span(span)

  ### Adding Attributes

      span = Imprint.start_span("process_order")
      |> Imprint.set_attribute("order.id", order_id)
      |> Imprint.set_attribute("order.total", total)

  ### Recording Errors

      span = Imprint.start_span("risky_operation")
      try do
        risky_operation()
      rescue
        e ->
          Imprint.record_error(span, e)
          reraise e, __STACKTRACE__
      after
        Imprint.end_span(span)
      end
  """

  alias Imprint.{Client, Span, Context}

  @sdk_name "imprint-elixir"
  @sdk_version "0.1.0"
  @sdk_language "elixir"

  @doc """
  Starts a new span.

  ## Options

    * `:kind` - Span kind: "internal", "server", "client", "producer", "consumer"
    * `:parent_id` - Parent span ID for manual context propagation
    * `:trace_id` - Trace ID for manual context propagation

  ## Examples

      span = Imprint.start_span("process_order")

      span = Imprint.start_span("db_query", kind: "client")
  """
  def start_span(name, opts \\ []) do
    kind = Keyword.get(opts, :kind, "internal")
    parent_id = Keyword.get(opts, :parent_id)
    trace_id = Keyword.get(opts, :trace_id) || generate_trace_id()

    %Span{
      trace_id: trace_id,
      span_id: generate_span_id(),
      parent_id: parent_id,
      namespace: service_name(),
      name: name,
      kind: kind,
      start_time: DateTime.utc_now(),
      attributes: %{}
    }
  end

  @doc """
  Starts a new span with context propagation.

  Returns `{context, span}` where context can be passed to child spans.

  ## Examples

      {ctx, span} = Imprint.start_span_with_context("http_request")

      # Child inherits trace_id
      {_, child} = Imprint.start_span_with_context("db_query", ctx)
  """
  def start_span_with_context(name, parent_context \\ nil, opts \\ []) do
    kind = Keyword.get(opts, :kind, "internal")

    {trace_id, parent_id} =
      case parent_context do
        %Context{trace_id: tid, span_id: sid} -> {tid, sid}
        _ -> {generate_trace_id(), nil}
      end

    span = %Span{
      trace_id: trace_id,
      span_id: generate_span_id(),
      parent_id: parent_id,
      namespace: service_name(),
      name: name,
      kind: kind,
      start_time: DateTime.utc_now(),
      attributes: %{}
    }

    context = %Context{
      trace_id: trace_id,
      span_id: span.span_id
    }

    {context, span}
  end

  @doc """
  Ends a span and sends it to Imprint.

  ## Examples

      span = Imprint.start_span("process_order")
      # ... do work ...
      Imprint.end_span(span)
  """
  def end_span(%Span{} = span) do
    duration_ns = DateTime.diff(DateTime.utc_now(), span.start_time, :nanosecond)

    completed_span =
      span
      |> Map.put(:duration_ns, duration_ns)
      |> add_sdk_attributes()

    Client.record_span(completed_span)
    :ok
  end

  @doc """
  Sets an attribute on a span.

  Returns the updated span.

  ## Examples

      span = Imprint.start_span("process_order")
      |> Imprint.set_attribute("order.id", "ord-123")
      |> Imprint.set_attribute("order.total", 99.99)
  """
  def set_attribute(%Span{attributes: attrs} = span, key, value) do
    %{span | attributes: Map.put(attrs, to_string(key), to_string(value))}
  end

  @doc """
  Records an error on a span.

  ## Examples

      try do
        risky_operation()
      rescue
        e ->
          Imprint.record_error(span, e)
          reraise e, __STACKTRACE__
      end
  """
  def record_error(%Span{} = span, error) do
    error_message =
      case error do
        %{message: msg} -> msg
        %{__struct__: struct} -> "#{inspect(struct)}: #{inspect(error)}"
        msg when is_binary(msg) -> msg
        _ -> inspect(error)
      end

    %{span | error_data: error_message}
  end

  @doc """
  Sets the HTTP status code on a span.

  ## Examples

      span = Imprint.set_status(span, 200)
  """
  def set_status(%Span{} = span, status_code) when is_integer(status_code) do
    %{span | status_code: status_code}
  end

  @doc """
  Returns the W3C Trace Context traceparent string.

  Format: `00-{trace_id}-{span_id}-01`

  ## Examples

      traceparent = Imprint.traceparent(span)
      # => "00-abc123...-def456...-01"
  """
  def traceparent(%Span{trace_id: trace_id, span_id: span_id}) do
    "00-#{trace_id}-#{span_id}-01"
  end

  @doc """
  Parses a W3C Trace Context traceparent header.

  Returns `{:ok, context}` or `:error`.

  ## Examples

      case Imprint.parse_traceparent(header) do
        {:ok, ctx} -> Imprint.start_span_with_context("handler", ctx)
        :error -> Imprint.start_span_with_context("handler")
      end
  """
  def parse_traceparent(header) when is_binary(header) do
    case String.split(header, "-") do
      ["00", trace_id, span_id, _flags] when byte_size(trace_id) == 32 and byte_size(span_id) == 16 ->
        {:ok, %Context{trace_id: trace_id, span_id: span_id}}

      _ ->
        :error
    end
  end

  def parse_traceparent(_), do: :error

  @doc """
  Records an instant event (0 duration span).

  Useful for logging events, metrics, or markers within a trace.

  ## Examples

      Imprint.record_event("user.login", %{user_id: user.id})
  """
  def record_event(name, attributes \\ %{}, parent_context \\ nil) do
    {trace_id, parent_id} =
      case parent_context do
        %Context{trace_id: tid, span_id: sid} -> {tid, sid}
        _ -> {generate_trace_id(), nil}
      end

    event = %Span{
      trace_id: trace_id,
      span_id: generate_span_id(),
      parent_id: parent_id,
      namespace: service_name(),
      name: name,
      kind: "event",
      start_time: DateTime.utc_now(),
      duration_ns: 0,
      attributes: stringify_attributes(attributes)
    }
    |> add_sdk_attributes()

    Client.record_span(event)
    :ok
  end

  # Private functions

  defp generate_trace_id do
    :crypto.strong_rand_bytes(16) |> Base.encode16(case: :lower)
  end

  defp generate_span_id do
    :crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower)
  end

  defp service_name do
    Application.get_env(:imprint, :service_name, "unknown-service")
  end

  defp add_sdk_attributes(%Span{attributes: attrs} = span) do
    sdk_attrs = %{
      "telemetry.sdk.name" => @sdk_name,
      "telemetry.sdk.version" => @sdk_version,
      "telemetry.sdk.language" => @sdk_language
    }

    %{span | attributes: Map.merge(attrs, sdk_attrs)}
  end

  defp stringify_attributes(attrs) when is_map(attrs) do
    Map.new(attrs, fn {k, v} -> {to_string(k), to_string(v)} end)
  end
end
