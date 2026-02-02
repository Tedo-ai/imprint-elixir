defmodule Imprint.Client do
  @moduledoc """
  GenServer that batches and sends spans to Imprint.

  Spans are buffered and sent in batches every 5 seconds or when
  the buffer reaches 100 spans, whichever comes first.

  ## Configuration

      config :imprint,
        api_key: "imp_live_...",
        service_name: "my-service",
        ingest_url: "https://ingest.imprint.cloud/v1/spans"
  """

  use GenServer
  require Logger

  @batch_size 100
  @flush_interval 5_000

  # Public API

  @doc """
  Starts the client GenServer.
  """
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Records a span to be sent to Imprint.

  The span is queued and sent in the next batch.
  """
  def record_span(span) do
    GenServer.cast(__MODULE__, {:record_span, span})
  end

  @doc """
  Forces an immediate flush of all buffered spans.
  """
  def flush do
    GenServer.call(__MODULE__, :flush)
  end

  # GenServer callbacks

  @impl true
  def init(_opts) do
    schedule_flush()

    state = %{
      buffer: [],
      config: load_config()
    }

    {:ok, state}
  end

  @impl true
  def handle_cast({:record_span, span}, state) do
    buffer = [span | state.buffer]

    if length(buffer) >= @batch_size do
      send_batch(buffer, state.config)
      {:noreply, %{state | buffer: []}}
    else
      {:noreply, %{state | buffer: buffer}}
    end
  end

  @impl true
  def handle_call(:flush, _from, state) do
    if state.buffer != [] do
      send_batch(state.buffer, state.config)
    end

    {:reply, :ok, %{state | buffer: []}}
  end

  @impl true
  def handle_info(:flush, state) do
    if state.buffer != [] do
      send_batch(state.buffer, state.config)
    end

    schedule_flush()
    {:noreply, %{state | buffer: []}}
  end

  # Private functions

  defp schedule_flush do
    Process.send_after(self(), :flush, @flush_interval)
  end

  defp load_config do
    %{
      api_key: Application.get_env(:imprint, :api_key),
      ingest_url:
        Application.get_env(:imprint, :ingest_url, "https://ingest.imprint.cloud/v1/spans")
    }
  end

  defp send_batch(spans, config) do
    if is_nil(config.api_key) or config.api_key == "" do
      Logger.debug("[Imprint] No API key configured, dropping #{length(spans)} spans")
      :ok
    else
      do_send_batch(spans, config)
    end
  end

  defp do_send_batch(spans, config) do
    payload = Jason.encode!(spans)

    case Req.post(config.ingest_url,
           body: payload,
           headers: [
             {"content-type", "application/json"},
             {"authorization", "Bearer #{config.api_key}"}
           ],
           receive_timeout: 5_000
         ) do
      {:ok, %{status: status}} when status in 200..299 ->
        Logger.debug("[Imprint] Sent batch of #{length(spans)} spans")
        :ok

      {:ok, %{status: status, body: body}} ->
        Logger.warning("[Imprint] Ingest returned #{status}: #{inspect(body)}")
        :error

      {:error, reason} ->
        Logger.warning("[Imprint] Failed to send spans: #{inspect(reason)}")
        :error
    end
  end
end
