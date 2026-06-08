# Imprint Elixir SDK

Distributed tracing SDK for Elixir applications. Send traces to [Imprint](https://imprint.cloud).

## Installation

Add `imprint` to your dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:imprint, "~> 0.1.0"}
  ]
end
```

## Configuration

Configure Imprint in your `config/config.exs`:

```elixir
config :imprint,
  api_key: System.get_env("IMPRINT_API_KEY"),
  service_name: "my-service",
  ingest_url: "https://ingest.imprint.cloud/v1/spans"
```

For production, use `config/runtime.exs`:

```elixir
config :imprint,
  api_key: System.fetch_env!("IMPRINT_API_KEY"),
  service_name: "my-service"
```

## Quick Start

### Basic Tracing

```elixir
# Start a span
span = Imprint.start_span("process_order")

# Do work...
process_order(order)

# End the span
Imprint.end_span(span)
```

### With Context (Parent/Child Spans)

```elixir
# Start a root span
{ctx, span} = Imprint.start_span_with_context("http_request")

# Child span inherits trace_id
{ctx2, db_span} = Imprint.start_span_with_context("database_query", ctx, kind: "client")
# ... query database ...
Imprint.end_span(db_span)

# Another child span
{_, cache_span} = Imprint.start_span_with_context("cache_lookup", ctx)
# ... check cache ...
Imprint.end_span(cache_span)

# End root span
Imprint.end_span(span)
```

### Adding Attributes

```elixir
span = Imprint.start_span("process_order")
|> Imprint.set_attribute("order.id", order.id)
|> Imprint.set_attribute("order.total", order.total)
|> Imprint.set_attribute("customer.id", customer.id)

# Do work...

Imprint.end_span(span)
```

### Error Handling

```elixir
span = Imprint.start_span("risky_operation")
try do
  risky_operation()
rescue
  e ->
    span = Imprint.record_error(span, e)
    reraise e, __STACKTRACE__
after
  Imprint.end_span(span)
end
```

### Recording Events

For instant events (0 duration):

```elixir
# Simple event
Imprint.record_event("user.login", %{user_id: user.id})

# Event with parent context
Imprint.record_event("cache.miss", %{key: cache_key}, ctx)
```

## Phoenix Integration

### Automatic HTTP Tracing

Add the plug to your endpoint or router:

```elixir
# In endpoint.ex
plug Imprint.Plug

# Or in router.ex pipeline
pipeline :api do
  plug Imprint.Plug
end
```

Configure which paths to skip:

```elixir
plug Imprint.Plug,
  ignore_paths: ["/health", "/ready"],
  ignore_prefixes: ["/static/", "/assets/"]
```

### Accessing Trace Context in Controllers

```elixir
def show(conn, %{"id" => id}) do
  # Get the trace context from the plug
  ctx = conn.assigns[:imprint_context]

  # Create child spans
  {_, span} = Imprint.start_span_with_context("fetch_user", ctx, kind: "client")
  user = Users.get_user!(id)
  Imprint.end_span(span)

  render(conn, :show, user: user)
end
```

### Distributed Tracing

The plug automatically:
- Parses incoming `traceparent` headers
- Propagates trace context in response headers
- Links spans across service boundaries

## Span Kinds

- `"server"` - Server-side HTTP handlers
- `"client"` - Outgoing HTTP/database calls
- `"internal"` - Internal operations (default)
- `"producer"` - Message queue producers
- `"consumer"` - Message queue consumers
- `"event"` - Instant events (0 duration)

## W3C Trace Context

Generate traceparent headers for outgoing requests:

```elixir
{ctx, span} = Imprint.start_span_with_context("outgoing_request", parent_ctx, kind: "client")

# Get traceparent header
traceparent = Imprint.traceparent(span)

# Make HTTP request with trace context
Req.get!(url, headers: [{"traceparent", traceparent}])

Imprint.end_span(span)
```

Parse incoming traceparent:

```elixir
case Imprint.parse_traceparent(header) do
  {:ok, ctx} ->
    {_, span} = Imprint.start_span_with_context("handler", ctx)
    # ...
  :error ->
    # Start new trace
    {_, span} = Imprint.start_span_with_context("handler")
    # ...
end
```

## Manual Flush

Force immediate send of buffered spans:

```elixir
Imprint.Client.flush()
```

## Environment Variables

| Variable | Description | Default |
|----------|-------------|---------|
| `IMPRINT_API_KEY` | API key from Imprint project | Required |
| `IMPRINT_INGEST_URL` | Ingest endpoint URL | `https://ingest.imprint.cloud/v1/spans` |

## License

MIT

## Async Export Rule

Imprint SDKs **must not perform HTTP on the caller (request) thread**. Recording
a span/log/metric is a non-blocking enqueue; reaching `batch_size` signals the
background worker, which owns all export I/O. Buffer overflow drops (backpressure).
Synchronous flush is only allowed at shutdown.

**This SDK:** ⚠️ must fix — recording is an async cast (caller safe), but HTTP runs inside the GenServer and head-of-line-blocks telemetry; offload the flush to a Task/sender process.

Full rule + runtime-specific guidance: `imprint-internal/docs/sdk-async-export-rule.md`.
