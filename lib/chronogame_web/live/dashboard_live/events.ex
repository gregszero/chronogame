defmodule ChronogameWeb.DashboardLive.Events do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Analytics
  alias Chronogame.Analytics.Payload

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Chronogame.PubSub, "events:all")
    end

    {:ok,
     socket
     |> assign(:filter_name, "")
     |> assign(:filter_player, "")
     |> assign(:filter_payload_key, "")
     |> assign(:filter_payload_value, "")
     |> assign(:expanded_id, nil)
     |> assign(:page_title, "Events")
     |> load_events()}
  end

  @impl true
  def handle_event("filter", params, socket) do
    {:noreply,
     socket
     |> assign(:filter_name, params["name"] || "")
     |> assign(:filter_player, params["player"] || "")
     |> assign(:filter_payload_key, params["payload_key"] || "")
     |> assign(:filter_payload_value, params["payload_value"] || "")
     |> load_events()}
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    expanded = if socket.assigns.expanded_id == id, do: nil, else: id
    {:noreply, assign(socket, :expanded_id, expanded)}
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

      not Payload.matches?(
        event_payload(event),
        socket.assigns.filter_payload_key,
        socket.assigns.filter_payload_value
      ) ->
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
      current_path={assigns[:current_path]}
      page_title="Events"
    >
      <form id="events-filter" phx-change="filter" class="mb-4 grid gap-3 md:grid-cols-4">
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
        <input
          type="text"
          name="payload_key"
          value={@filter_payload_key}
          placeholder="Payload key, e.g. map"
          class="rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
        />
        <input
          type="text"
          name="payload_value"
          value={@filter_payload_value}
          placeholder="Payload value, e.g. harbor"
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
              <th class="px-4 py-3">Details</th>
              <th class="px-4 py-3">Player</th>
              <th class="px-4 py-3">Session</th>
              <th class="px-4 py-3">Platform</th>
              <th class="px-4 py-3">Schema</th>
            </tr>
          </thead>
          <tbody>
            <%= for event <- @events do %>
              <tr
                id={"event-#{event_id(event)}"}
                phx-click="toggle"
                phx-value-id={event_id(event)}
                class="cursor-pointer border-t border-white/5 hover:bg-white/5"
              >
                <td class="px-4 py-2 text-slate-400">{format_dt(event_time(event))}</td>
                <td class="px-4 py-2">{event_game(event)}</td>
                <td class="px-4 py-2 text-cyan-300">{event.name}</td>
                <td
                  class="max-w-xs truncate px-4 py-2 text-slate-300"
                  title={Payload.summarize(event)}
                >
                  {Payload.summarize(event)}
                </td>
                <td class="px-4 py-2">{event.install_id}</td>
                <td class="px-4 py-2 text-slate-400">
                  <.link
                    :if={
                      event.session_id && ChronogameWeb.SessionLinks.slug_for(event, @current_game)
                    }
                    navigate={
                      ChronogameWeb.SessionLinks.path(
                        ChronogameWeb.SessionLinks.slug_for(event, @current_game),
                        event.session_id
                      )
                    }
                    class="text-cyan-300"
                  >
                    {event.session_id}
                  </.link>
                  <span :if={is_nil(event.session_id) or event.session_id == ""}>—</span>
                </td>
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
              <tr :if={@expanded_id == event_id(event)} class="border-t border-white/5 bg-black/30">
                <td colspan="8" class="px-4 py-3">
                  <pre class="overflow-x-auto text-xs text-slate-300">{Payload.pretty(event_payload(event))}</pre>
                </td>
              </tr>
            <% end %>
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
        player: socket.assigns.filter_player,
        payload_key: socket.assigns.filter_payload_key,
        payload_value: socket.assigns.filter_payload_value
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

  defp event_payload(%{payload: payload}) when is_map(payload), do: payload
  defp event_payload(_), do: %{}

  defp event_id(%{event_id: id}), do: to_string(id)
  defp event_id(_), do: "unknown"
end
