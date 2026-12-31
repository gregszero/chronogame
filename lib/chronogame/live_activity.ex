defmodule Chronogame.LiveActivity do
  @moduledoc """
  Tracks recently active game sessions from ingest traffic.

  Game clients do not open dashboard sockets in v1, so "players now" is
  derived from this sliding window rather than Presence. Dashboard admins
  are tracked separately with Phoenix.Presence.
  """

  use GenServer

  @window_ms 5 * 60 * 1000

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, %{}, name: __MODULE__)
  end

  def track(game_id, session_id, player_id) do
    GenServer.cast(__MODULE__, {:track, game_id, session_id, player_id})
  end

  def snapshot(game_id \\ nil) do
    GenServer.call(__MODULE__, {:snapshot, game_id})
  end

  @impl true
  def init(_) do
    schedule_sweep()
    {:ok, %{entries: %{}}}
  end

  @impl true
  def handle_cast({:track, game_id, session_id, player_id}, state) do
    key = {game_id, session_id || player_id || System.unique_integer()}
    entry = %{game_id: game_id, session_id: session_id, player_id: player_id, at: now_ms()}
    {:noreply, put_in(state, [:entries, key], entry)}
  end

  @impl true
  def handle_call({:snapshot, game_id}, _from, state) do
    cutoff = now_ms() - @window_ms

    entries =
      state.entries
      |> Map.values()
      |> Enum.filter(&(&1.at >= cutoff))
      |> then(fn list ->
        if game_id, do: Enum.filter(list, &(&1.game_id == game_id)), else: list
      end)

    sessions =
      entries |> Enum.map(& &1.session_id) |> Enum.reject(&is_nil/1) |> Enum.uniq() |> length()

    players =
      entries |> Enum.map(& &1.player_id) |> Enum.reject(&is_nil/1) |> Enum.uniq() |> length()

    {:reply, %{sessions: sessions, players: players, events_window: length(entries)}, state}
  end

  @impl true
  def handle_info(:sweep, state) do
    cutoff = now_ms() - @window_ms
    entries = Map.filter(state.entries, fn {_k, v} -> v.at >= cutoff end)
    schedule_sweep()
    {:noreply, %{state | entries: entries}}
  end

  defp schedule_sweep, do: Process.send_after(self(), :sweep, 30_000)
  defp now_ms, do: System.monotonic_time(:millisecond)
end
