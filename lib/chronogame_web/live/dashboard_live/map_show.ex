defmodule ChronogameWeb.DashboardLive.MapShow do
  use ChronogameWeb, :live_view

  alias Chronogame.Heatmaps
  alias Chronogame.Maps

  @impl true
  def mount(%{"map_id" => map_id}, _session, socket) do
    game = socket.assigns.current_game
    map_id = URI.decode(map_id)

    {:ok,
     socket
     |> assign(:map_id, map_id)
     |> assign(:page_title, map_id)
     |> assign(:layers, %{tap: true, hint: true, found: true, stuck: true})
     |> assign_filters(default_filters())
     |> load_map(game, map_id)}
  end

  @impl true
  def handle_event("filter", params, socket) do
    params = params["heatmap"] || params

    filters = %{
      "from" => params["from"] || socket.assigns.filters["from"],
      "to" => params["to"] || socket.assigns.filters["to"],
      "map_version" => params["map_version"] || "",
      "platform" => params["platform"] || ""
    }

    {:noreply,
     socket
     |> assign_filters(filters)
     |> load_heatmap()}
  end

  def handle_event("toggle_layer", %{"layer" => layer}, socket) do
    layers =
      case layer do
        "tap" -> Map.update!(socket.assigns.layers, :tap, &(!&1))
        "hint" -> Map.update!(socket.assigns.layers, :hint, &(!&1))
        "found" -> Map.update!(socket.assigns.layers, :found, &(!&1))
        "stuck" -> Map.update!(socket.assigns.layers, :stuck, &(!&1))
        _ -> socket.assigns.layers
      end

    {:noreply,
     socket
     |> assign(:layers, layers)
     |> push_heatmap()}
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
      page_title={@page_title}
    >
      <div class="mb-4 flex flex-wrap items-center justify-between gap-3">
        <div>
          <.link
            navigate={~p"/dashboard/games/#{@current_game.slug}/maps"}
            class="text-xs uppercase tracking-[0.2em] text-cyan-300 hover:text-cyan-200"
          >
            Maps
          </.link>
          <h2 class="mt-1 text-lg font-semibold">{@map_name}</h2>
          <p class="text-sm text-slate-400">
            {@map_id}
            <span :if={@game_map}> · {@game_map.version} · {@game_map.width}x{@game_map.height}</span>
            <span :if={!@game_map}> · no image uploaded, drawing a grid</span>
          </p>
        </div>
      </div>

      <.form
        for={@form}
        id="heatmap-filters"
        phx-change="filter"
        class="mb-4 grid gap-3 rounded-2xl border border-white/10 bg-white/5 p-4 md:grid-cols-4"
      >
        <.input
          field={@form[:from]}
          type="date"
          label="From"
          class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
        />
        <.input
          field={@form[:to]}
          type="date"
          label="To"
          class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
        />
        <.input
          field={@form[:map_version]}
          type="select"
          label="Map version"
          prompt="All versions"
          options={@version_options}
          class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
        />
        <.input
          field={@form[:platform]}
          type="select"
          label="Platform"
          prompt="All platforms"
          options={@platform_options}
          class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
        />
      </.form>

      <div class="mb-4 flex flex-wrap gap-2">
        <button
          id="layer-tap"
          type="button"
          phx-click="toggle_layer"
          phx-value-layer="tap"
          class={layer_class(@layers.tap, "cyan")}
        >
          Taps
        </button>
        <button
          id="layer-hint"
          type="button"
          phx-click="toggle_layer"
          phx-value-layer="hint"
          class={layer_class(@layers.hint, "amber")}
        >
          Hint-used targets
        </button>
        <button
          id="layer-found"
          type="button"
          phx-click="toggle_layer"
          phx-value-layer="found"
          class={layer_class(@layers.found, "emerald")}
        >
          Found points
        </button>
        <button
          id="layer-stuck"
          type="button"
          phx-click="toggle_layer"
          phx-value-layer="stuck"
          class={layer_class(@layers.stuck, "rose")}
        >
          Stuck points
        </button>
      </div>

      <section class="grid gap-4 lg:grid-cols-[minmax(0,2fr)_minmax(16rem,1fr)]">
        <div
          id="map-heatmap"
          phx-hook="HeatmapCanvas"
          phx-update="ignore"
          data-heatmap={Jason.encode!(@heatmap_payload)}
          class="overflow-hidden rounded-2xl border border-white/10 bg-[#0b1224]"
        >
          <canvas
            id="heatmap-canvas"
            class="block w-full"
            style={"aspect-ratio: #{@heatmap.bounds.max_x - @heatmap.bounds.min_x} / #{@heatmap.bounds.max_y - @heatmap.bounds.min_y}; max-height: min(70vh, 640px);"}
          ></canvas>
        </div>

        <aside class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <h3 class="text-sm font-semibold">Density</h3>
          <p class="mt-1 text-xs text-slate-500">
            Server-side grid {@heatmap.cols}×{@heatmap.rows}. Hover a cell for counts.
          </p>
          <dl class="mt-4 space-y-3 text-sm">
            <.stat label="Taps" value={format_weight(@heatmap.totals["tap"])} />
            <.stat label="Hint-used targets" value={format_weight(@heatmap.totals["hint"])} />
            <.stat label="Found points" value={format_weight(@heatmap.totals["found"])} />
            <.stat label="Stuck points" value={format_weight(@heatmap.totals["stuck"])} />
          </dl>
          <p class="mt-4 text-xs leading-5 text-slate-500">
            Stuck points mark repeated taps that never found an object, or a long camera focus
            before a hint. Opted-out and deleted players are excluded.
          </p>
        </aside>
      </section>
    </Layouts.app>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true

  defp stat(assigns) do
    ~H"""
    <div class="flex items-center justify-between gap-3">
      <dt class="text-slate-400">{@label}</dt>
      <dd class="font-medium text-slate-100">{@value}</dd>
    </div>
    """
  end

  defp load_map(socket, game, map_id) do
    versions = Heatmaps.map_versions(game.id, map_id)
    platforms = Heatmaps.platforms(game.id, map_id)
    version = socket.assigns.filters["map_version"]
    game_map = Maps.map_for_replay(game.id, map_id, blank_to_nil(version))

    socket
    |> assign(:versions, versions)
    |> assign(:platforms, platforms)
    |> assign(:version_options, Enum.map(versions, &{&1, &1}))
    |> assign(:platform_options, Enum.map(platforms, &{&1, &1}))
    |> assign(:game_map, game_map)
    |> assign(:map_name, (game_map && (game_map.name || game_map.map_id)) || map_id)
    |> load_heatmap()
  end

  defp load_heatmap(socket) do
    game = socket.assigns.current_game
    map_id = socket.assigns.map_id
    filters = socket.assigns.filters
    version = blank_to_nil(filters["map_version"])
    game_map = Maps.map_for_replay(game.id, map_id, version)
    bounds = Heatmaps.bounds_for(game.id, map_id, version)

    heatmap =
      Heatmaps.aggregate(game.id, map_id,
        from: parse_day_start(filters["from"]),
        to: parse_day_end(filters["to"]),
        map_version: version,
        platform: blank_to_nil(filters["platform"]),
        bounds: bounds
      )

    socket
    |> assign(:game_map, game_map)
    |> assign(:heatmap, heatmap)
    |> assign(:heatmap_payload, payload(heatmap, game_map, socket.assigns.layers))
    |> push_heatmap()
  end

  defp push_heatmap(socket) do
    if connected?(socket) do
      payload = payload(socket.assigns.heatmap, socket.assigns.game_map, socket.assigns.layers)
      push_event(socket, "heatmap:update", payload)
    else
      socket
    end
  end

  defp payload(heatmap, game_map, layers) do
    %{
      bounds: heatmap.bounds,
      cols: heatmap.cols,
      rows: heatmap.rows,
      max_weight: heatmap.max_weight,
      map_url: game_map && Maps.image_url(game_map),
      layers: layers,
      cells:
        Enum.map(heatmap.cells, fn cell ->
          %{gx: cell.gx, gy: cell.gy, kind: cell.kind, weight: cell.weight, count: cell.count}
        end)
    }
  end

  defp assign_filters(socket, filters) do
    socket
    |> assign(:filters, filters)
    |> assign(:form, to_form(filters, as: :heatmap))
  end

  defp default_filters do
    today = Date.utc_today()

    %{
      "from" => Date.to_iso8601(Date.add(today, -14)),
      "to" => Date.to_iso8601(today),
      "map_version" => "",
      "platform" => ""
    }
  end

  defp parse_day_start(value) do
    case Date.from_iso8601(to_string(value)) do
      {:ok, date} -> DateTime.new!(date, ~T[00:00:00], "Etc/UTC")
      _ -> DateTime.add(DateTime.utc_now(), -14, :day)
    end
  end

  defp parse_day_end(value) do
    case Date.from_iso8601(to_string(value)) do
      {:ok, date} -> date |> Date.add(1) |> DateTime.new!(~T[00:00:00], "Etc/UTC")
      _ -> DateTime.add(DateTime.utc_now(), 1, :day)
    end
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp format_weight(nil), do: "0"
  defp format_weight(value) when is_integer(value), do: Integer.to_string(value)

  defp format_weight(value) when is_float(value) do
    if value == Float.round(value) do
      trunc(value) |> Integer.to_string()
    else
      :erlang.float_to_binary(value, decimals: 1)
    end
  end

  defp layer_class(true, "cyan"),
    do:
      "rounded-xl bg-cyan-400 px-3 py-2 text-sm font-semibold text-slate-950 transition hover:bg-cyan-300"

  defp layer_class(true, "amber"),
    do:
      "rounded-xl bg-amber-400 px-3 py-2 text-sm font-semibold text-slate-950 transition hover:bg-amber-300"

  defp layer_class(true, "emerald"),
    do:
      "rounded-xl bg-emerald-400 px-3 py-2 text-sm font-semibold text-slate-950 transition hover:bg-emerald-300"

  defp layer_class(true, "rose"),
    do:
      "rounded-xl bg-rose-400 px-3 py-2 text-sm font-semibold text-slate-950 transition hover:bg-rose-300"

  defp layer_class(false, _),
    do:
      "rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-300 transition hover:bg-white/10"
end
