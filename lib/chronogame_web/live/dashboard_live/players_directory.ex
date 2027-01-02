defmodule ChronogameWeb.DashboardLive.PlayersDirectory do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Players

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket |> assign(:search, "") |> load_players()}
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, socket |> assign(:search, q) |> load_players()}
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
      page_title="Directory"
    >
      <div class="mb-4 flex flex-wrap items-center justify-between gap-3">
        <.link
          navigate={~p"/dashboard/games/#{@current_game.slug}/players"}
          class="text-sm text-cyan-300 hover:underline"
        >
          ← Players dashboard
        </.link>
      </div>

      <form id="player-directory-search" phx-change="search" class="mb-4">
        <input
          type="text"
          name="q"
          value={@search}
          placeholder="Search install id"
          class="w-full max-w-md rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
        />
      </form>

      <div class="overflow-hidden rounded-2xl border border-white/10">
        <table class="min-w-full text-sm">
          <thead class="bg-white/5 text-left text-slate-400">
            <tr>
              <th class="px-4 py-3">Install</th>
              <th class="px-4 py-3">Platform</th>
              <th class="px-4 py-3">App version</th>
              <th class="px-4 py-3">Device</th>
              <th class="px-4 py-3">First seen</th>
              <th class="px-4 py-3">Last seen</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={player <- @players} class="border-t border-white/5 hover:bg-white/5">
              <td class="px-4 py-2">
                <.link
                  navigate={~p"/dashboard/games/#{@current_game.slug}/players/#{player.id}"}
                  class="text-cyan-300 hover:underline"
                >
                  {player.install_id}
                </.link>
              </td>
              <td class="px-4 py-2">{player.platform}</td>
              <td class="px-4 py-2">{player.app_version}</td>
              <td class="px-4 py-2">{player.device_model || player.device_type || "—"}</td>
              <td class="px-4 py-2 text-slate-400">{format_dt(player.first_seen_at)}</td>
              <td class="px-4 py-2 text-slate-400">{format_dt(player.last_seen_at)}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </Layouts.app>
    """
  end

  defp load_players(socket) do
    players =
      Players.list_players(socket.assigns.current_game.id,
        search: socket.assigns.search,
        limit: 100
      )

    assign(socket, :players, players)
  end
end
