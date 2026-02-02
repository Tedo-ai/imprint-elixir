defmodule Imprint.Plug do
  @moduledoc """
  Plug middleware for automatic HTTP request tracing.

  ## Usage in Phoenix

  Add to your endpoint:

      plug Imprint.Plug

  Or in a router pipeline:

      pipeline :api do
        plug Imprint.Plug
      end

  ## Options

    * `:ignore_paths` - List of paths to skip tracing (default: ["/health", "/metrics"])
    * `:ignore_prefixes` - Path prefixes to skip (default: ["/static/", "/assets/"])

  ## Example

      plug Imprint.Plug,
        ignore_paths: ["/health", "/ready"],
        ignore_prefixes: ["/static/"]

  ## Context Propagation

  The plug automatically:
  - Parses incoming `traceparent` headers for distributed tracing
  - Adds trace context to `conn.assigns` as `:imprint_context`
  - Sets response header `traceparent` for downstream services
  """

  @behaviour Plug

  import Plug.Conn
  alias Imprint.Context

  @default_ignore_paths ["/health", "/metrics", "/ready", "/live"]
  @default_ignore_prefixes ["/static/", "/assets/", "/favicon"]

  @impl true
  def init(opts) do
    %{
      ignore_paths: Keyword.get(opts, :ignore_paths, @default_ignore_paths),
      ignore_prefixes: Keyword.get(opts, :ignore_prefixes, @default_ignore_prefixes)
    }
  end

  @impl true
  def call(conn, opts) do
    if should_trace?(conn, opts) do
      trace_request(conn)
    else
      conn
    end
  end

  defp should_trace?(conn, opts) do
    path = conn.request_path

    not Enum.member?(opts.ignore_paths, path) and
      not Enum.any?(opts.ignore_prefixes, &String.starts_with?(path, &1))
  end

  defp trace_request(conn) do
    # Parse incoming traceparent header
    parent_context = parse_parent_context(conn)

    # Start server span
    {ctx, span} = Imprint.start_span_with_context(span_name(conn), parent_context, kind: "server")

    # Store context in conn for child spans
    conn = assign(conn, :imprint_context, ctx)
    conn = assign(conn, :imprint_span, span)

    # Add trace context to response headers
    conn = put_resp_header(conn, "traceparent", Context.to_traceparent(ctx))

    # Register callback to end span when response is sent
    register_before_send(conn, fn conn ->
      span = conn.assigns[:imprint_span]

      span =
        span
        |> Imprint.set_status(conn.status)
        |> Imprint.set_attribute("http.method", conn.method)
        |> Imprint.set_attribute("http.route", conn.request_path)
        |> Imprint.set_attribute("http.status_code", conn.status)
        |> Imprint.set_attribute("http.target", conn.request_path)
        |> maybe_set_error(conn.status)

      Imprint.end_span(span)
      conn
    end)
  end

  defp parse_parent_context(conn) do
    case get_req_header(conn, "traceparent") do
      [header | _] -> Context.from_traceparent(header)
      _ -> nil
    end
  end

  defp span_name(conn) do
    "#{conn.method} #{conn.request_path}"
  end

  defp maybe_set_error(span, status) when status >= 500 do
    Imprint.record_error(span, "HTTP #{status}")
  end

  defp maybe_set_error(span, _status), do: span
end
