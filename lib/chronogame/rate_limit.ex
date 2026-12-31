defmodule Chronogame.RateLimit do
  @moduledoc """
  Small ETS sliding-window limiter used for admin login.
  """

  use GenServer

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, :ok, name: __MODULE__)
  end

  def hit(key, limit, window_ms) do
    GenServer.call(__MODULE__, {:hit, key, limit, window_ms})
  end

  @impl true
  def init(:ok) do
    table = :ets.new(__MODULE__, [:named_table, :public, :set, read_concurrency: true])
    {:ok, table}
  end

  @impl true
  def handle_call({:hit, key, limit, window_ms}, _from, table) do
    now = System.system_time(:millisecond)
    cutoff = now - window_ms

    timestamps =
      case :ets.lookup(table, key) do
        [{^key, list}] -> Enum.filter(list, &(&1 >= cutoff))
        [] -> []
      end

    if length(timestamps) >= limit do
      {:reply, {:error, :rate_limited}, table}
    else
      :ets.insert(table, {key, [now | timestamps]})
      {:reply, :ok, table}
    end
  end
end
