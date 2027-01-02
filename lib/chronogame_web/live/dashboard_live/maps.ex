defmodule ChronogameWeb.DashboardLive.Maps do
  use ChronogameWeb, :live_view

  alias Chronogame.Heatmaps
  alias Chronogame.Maps

  @impl true
  def mount(_params, _session, socket) do
    game = socket.assigns.current_game
    maps = Maps.list_maps(game.id)
    uploaded_ids = maps |> Enum.map(& &1.map_id) |> MapSet.new()

    heatmap_only =
      game.id
      |> Heatmaps.list_map_ids()
      |> Enum.reject(&MapSet.member?(uploaded_ids, &1))

    {:ok,
     assign(socket,
       maps: maps,
       heatmap_only: heatmap_only,
       missing: Maps.missing_maps(game.id),
       page_title: "Maps/Heatmaps"
     )}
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
      page_title="Maps/Heatmaps"
    >
      <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">Uploaded maps</h2>
        <div class="mt-4 grid gap-4 md:grid-cols-3">
          <.link
            :for={map <- @maps}
            navigate={~p"/dashboard/games/#{@current_game.slug}/maps/#{map.map_id}"}
            class="rounded-xl border border-white/10 bg-black/20 p-3 transition hover:border-cyan-400/40 hover:bg-black/30"
          >
            <img
              src={Maps.image_url(map)}
              alt={map.name || map.map_id}
              class="h-36 w-full rounded-lg object-cover"
            />
            <p class="mt-2 text-sm text-cyan-300">{map.name || map.map_id}</p>
            <p class="text-xs text-slate-400">
              {map.map_id} · {map.version} · {map.width}x{map.height}
            </p>
          </.link>
        </div>
        <p :if={@maps == []} class="mt-3 text-sm text-slate-500">No map images uploaded yet.</p>
      </section>

      <section class="mt-4 rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">Heatmaps without images</h2>
        <p class="mt-1 text-xs text-slate-500">
          Maps with replay or event activity and no uploaded image.
        </p>
        <ul class="mt-3 space-y-1 text-sm">
          <li :for={map_id <- @heatmap_only}>
            <.link
              navigate={~p"/dashboard/games/#{@current_game.slug}/maps/#{map_id}"}
              class="text-cyan-300 hover:text-cyan-200"
            >
              {map_id}
            </.link>
          </li>
        </ul>
        <p :if={@heatmap_only == []} class="mt-3 text-sm text-slate-500">None</p>
      </section>

      <section class="mt-4 rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">Missing images</h2>
        <p class="mt-1 text-xs text-slate-500">Maps seen in events with no uploaded image.</p>
        <ul class="mt-3 space-y-1 text-sm text-amber-200">
          <li :for={map_id <- @missing}>
            <.link
              navigate={~p"/dashboard/games/#{@current_game.slug}/maps/#{map_id}"}
              class="hover:text-amber-100"
            >
              {map_id}
            </.link>
          </li>
        </ul>
        <p :if={@missing == []} class="mt-3 text-sm text-slate-500">None</p>
      </section>
    </Layouts.app>
    """
  end
end
