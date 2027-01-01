defmodule ChronogameWeb.DashboardLive.Maps do
  use ChronogameWeb, :live_view

  alias Chronogame.Maps

  @impl true
  def mount(_params, _session, socket) do
    game = socket.assigns.current_game

    {:ok,
     assign(socket,
       maps: Maps.list_maps(game.id),
       missing: Maps.missing_maps(game.id),
       page_title: "Maps"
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
      page_title="Maps"
    >
      <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">Uploaded maps</h2>
        <div class="mt-4 grid gap-4 md:grid-cols-3">
          <article :for={map <- @maps} class="rounded-xl border border-white/10 bg-black/20 p-3">
            <img
              src={Maps.image_url(map)}
              alt={map.name || map.map_id}
              class="h-36 w-full rounded-lg object-cover"
            />
            <p class="mt-2 text-sm text-cyan-300">{map.name || map.map_id}</p>
            <p class="text-xs text-slate-400">
              {map.map_id} · {map.version} · {map.width}x{map.height}
            </p>
          </article>
        </div>
        <p :if={@maps == []} class="mt-3 text-sm text-slate-500">No map images uploaded yet.</p>
      </section>

      <section class="mt-4 rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">Missing images</h2>
        <p class="mt-1 text-xs text-slate-500">Maps seen in events with no uploaded image.</p>
        <ul class="mt-3 space-y-1 text-sm text-amber-200">
          <li :for={map_id <- @missing}>{map_id}</li>
        </ul>
        <p :if={@missing == []} class="mt-3 text-sm text-slate-500">None</p>
      </section>
    </Layouts.app>
    """
  end
end
