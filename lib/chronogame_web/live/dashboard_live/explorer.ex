defmodule ChronogameWeb.DashboardLive.Explorer do
  use ChronogameWeb, :live_view

  alias Chronogame.Analytics

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:hours, 24)
     |> assign(:event_name, "hint_used")
     |> assign(:property, "map")
     |> assign(:map_filter, "")
     |> load()}
  end

  @impl true
  def handle_event("query", params, socket) do
    {:noreply,
     socket
     |> assign(:event_name, params["event_name"] || "hint_used")
     |> assign(:property, params["property"] || "map")
     |> assign(:map_filter, params["map_filter"] || "")
     |> assign(:hours, parse_hours(params["hours"]))
     |> load()}
  end

  def handle_event("drill_map", %{"map" => map}, socket) do
    {:noreply,
     socket
     |> assign(:map_filter, map)
     |> assign(:property, "target")
     |> load()}
  end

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
      page_title="Explorer"
    >
      <form id="explorer-form" phx-change="query" class="mb-4 grid gap-3 md:grid-cols-4">
        <label class="text-xs text-slate-400">
          Event
          <select
            name="event_name"
            class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
          >
            <option :for={name <- @event_names} value={name} selected={@event_name == name}>
              {name}
            </option>
          </select>
        </label>
        <label class="text-xs text-slate-400">
          Group by
          <select
            name="property"
            class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
          >
            <option :for={key <- @payload_keys} value={key} selected={@property == key}>{key}</option>
          </select>
        </label>
        <label class="text-xs text-slate-400">
          Map filter
          <input
            type="text"
            name="map_filter"
            value={@map_filter}
            placeholder="optional, e.g. harbor"
            class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
          />
        </label>
        <label class="text-xs text-slate-400">
          Range
          <select
            name="hours"
            class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
          >
            <option value="24" selected={@hours == 24}>Last 24 hours</option>
            <option value="168" selected={@hours == 168}>Last 7 days</option>
            <option value="720" selected={@hours == 720}>Last 30 days</option>
          </select>
        </label>
      </form>

      <p class="mb-3 text-sm text-slate-400">
        {@event_name} grouped by {@property}
        <span :if={@map_filter != ""}> on map {@map_filter}</span>
        · last {@hours}h.
        <span :if={@property == "map"}>Click a map row to break that map down by target.</span>
      </p>

      <div class="overflow-hidden rounded-2xl border border-white/10">
        <table class="min-w-full text-sm">
          <thead class="bg-white/5 text-left text-slate-400">
            <tr>
              <th class="px-4 py-3">{@property}</th>
              <th class="px-4 py-3">Count</th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={row <- @rows}
              class="border-t border-white/5 hover:bg-white/5"
              phx-click={if(@property == "map" and row.value != "(missing)", do: "drill_map")}
              phx-value-map={row.value}
            >
              <td class="px-4 py-2 text-cyan-300">{row.value}</td>
              <td class="px-4 py-2">{row.count}</td>
            </tr>
          </tbody>
        </table>
        <p :if={@rows == []} class="px-4 py-6 text-sm text-slate-500">No matching events.</p>
      </div>
    </Layouts.app>
    """
  end

  defp load(socket) do
    game = socket.assigns.current_game
    names = Analytics.list_event_names(game.id)
    event_name = pick_name(socket.assigns.event_name, names)
    keys = Analytics.list_payload_keys(game.id, name: event_name)
    property = pick_property(socket.assigns.property, keys)

    rows =
      Analytics.payload_breakdown(game.id,
        name: event_name,
        property: property,
        map: socket.assigns.map_filter,
        hours: socket.assigns.hours
      )

    assign(socket,
      event_names: names,
      event_name: event_name,
      payload_keys: keys,
      property: property,
      rows: rows,
      page_title: "Explorer"
    )
  end

  defp pick_name(name, names) do
    cond do
      name in names -> name
      "hint_used" in names -> "hint_used"
      names != [] -> hd(names)
      true -> name || "hint_used"
    end
  end

  defp pick_property(property, keys) do
    cond do
      property in keys -> property
      "map" in keys -> "map"
      keys != [] -> hd(keys)
      true -> property || "map"
    end
  end

  defp parse_hours(value) when value in ["24", "168", "720"], do: String.to_integer(value)
  defp parse_hours(_), do: 24
end
