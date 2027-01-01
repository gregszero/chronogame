defmodule ChronogameWeb.DashboardLive.Events do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Analytics

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Chronogame.PubSub, "events:all")
    end

    {:ok,
     socket
     |> assign(:filter_name, "")
     |> assign(:filter_player, "")
     |> assign(:page_title, "Live events")
     |> load_events()}
  end

  @impl true
  def handle_event("filter", params, socket) do
    {:noreply,
     socket
     |> assign(:filter_name, params["name"] || "")
     |> assign(:filter_player, params["player"] || "")
     |> load_events()}
  end

  @impl true
  def handle_info({:new_event, event}, socket) do
    game = socket.assigns.current_game

    cond do
      game && event.game_id != game.id ->
        {:noreply, socket}

      socket.assigns.filter_name != "" and event.name != socket.assigns.filter_name ->
        {:noreply, socket}

      socket.assigns.filter_player != "" and event.install_id != socket.assigns.filter_player ->
        {:noreply, socket}

      true ->
        events = [event | socket.assigns.events] |> Enum.take(80)
        {:noreply, assign(socket, :events, events)}
    end
  end

  def handle_info(_, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      games={@games}
      current_game={@current_game}
      game_scope={@game_scope}
      page_title="Live event stream"
    >
      <form id="events-filter" phx-change="filter" class="mb-4 grid gap-3 md:grid-cols-3">
        <input
          type="text"
          name="name"
          value={@filter_name}
          placeholder="Filter by event name"
          class="rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
        />
        <input
          type="text"
          name="player"
          value={@filter_player}
          placeholder="Filter by install or player id"
          class="rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
        />
      </form>

      <div class="overflow-hidden rounded-2xl border border-white/10">
        <table class="min-w-full text-sm">
          <thead class="bg-white/5 text-left text-slate-400">
            <tr>
              <th class="px-4 py-3">Time</th>
              <th class="px-4 py-3">Game</th>
              <th class="px-4 py-3">Event</th>
              <th class="px-4 py-3">Player</th>
              <th class="px-4 py-3">Session</th>
              <th class="px-4 py-3">Platform</th>
              <th class="px-4 py-3">Schema</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={event <- @events} class="border-t border-white/5 hover:bg-white/5">
              <td class="px-4 py-2 text-slate-400">{format_dt(event_time(event))}</td>
              <td class="px-4 py-2">{event_game(event)}</td>
              <td class="px-4 py-2 text-cyan-300">{event.name}</td>
              <td class="px-4 py-2">{event.install_id}</td>
              <td class="px-4 py-2 text-slate-400">{event.session_id}</td>
              <td class="px-4 py-2">{event.platform}</td>
              <td class="px-4 py-2">
                <span
                  :if={schema_flag(event) == "unknown"}
                  class="rounded-full bg-amber-400/20 px-2 py-0.5 text-xs text-amber-200"
                >
                  unknown
                </span>
                <span :if={schema_flag(event) != "unknown"} class="text-xs text-slate-500">
                  {schema_flag(event) || "—"}
                </span>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </Layouts.app>
    """
  end

  defp load_events(socket) do
    game_id = socket.assigns.current_game && socket.assigns.current_game.id

    events =
      Analytics.list_recent_events(
        game_id: game_id,
        name: socket.assigns.filter_name,
        player: socket.assigns.filter_player
      )

    assign(socket, :events, events)
  end

  defp event_time(%{time: time}), do: time
  defp event_time(%{server_timestamp: time}), do: time
  defp event_time(_), do: nil

  defp event_game(%{game: %{name: name}}), do: name
  defp event_game(%{game_slug: slug}), do: slug
  defp event_game(_), do: "—"

  defp schema_flag(%{schema_flag: flag}), do: flag
  defp schema_flag(_), do: nil
end
