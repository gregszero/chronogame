defmodule ChronogameWeb.DashboardLive.Player do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.{Analytics, Players, Privacy}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    player = Players.get_player!(socket.assigns.current_game.id, id)

    {:ok,
     socket
     |> assign(:player, player)
     |> assign(:sessions, Players.list_sessions(player.id))
     |> assign(:events, Analytics.player_timeline(socket.assigns.current_game.id, player.id))}
  end

  @impl true
  def handle_event("delete", _params, socket) do
    player = socket.assigns.player
    {:ok, _} = Privacy.request_deletion(socket.assigns.current_game, player.install_id)

    {:noreply,
     socket
     |> put_flash(:info, "Deletion queued. Events and related rows will be removed.")
     |> push_navigate(
       to: ~p"/dashboard/games/#{socket.assigns.current_game.slug}/players/directory"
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
      page_title={"Player #{@player.install_id}"}
    >
      <div class="grid gap-4 lg:grid-cols-3">
        <section class="rounded-2xl border border-white/10 bg-white/5 p-4 lg:col-span-1">
          <h2 class="text-sm font-semibold">Profile</h2>
          <dl class="mt-3 space-y-2 text-sm text-slate-300">
            <div>
              <dt class="text-slate-500">Install</dt><dd>{@player.install_id}</dd>
            </div>
            <div>
              <dt class="text-slate-500">Platform</dt><dd>{@player.platform || "—"}</dd>
            </div>
            <div>
              <dt class="text-slate-500">App version</dt><dd>{@player.app_version || "—"}</dd>
            </div>
            <div>
              <dt class="text-slate-500">Content version</dt><dd>{@player.content_version || "—"}</dd>
            </div>
            <div>
              <dt class="text-slate-500">Device</dt>
              <dd>{@player.device_model || @player.device_type || "—"}</dd>
            </div>
            <div>
              <dt class="text-slate-500">Device tier</dt><dd>{@player.device_tier || "—"}</dd>
            </div>
            <div>
              <dt class="text-slate-500">OS</dt>
              <dd>{os_label(@player)}</dd>
            </div>
            <div>
              <dt class="text-slate-500">First seen</dt><dd>{format_dt(@player.first_seen_at)}</dd>
            </div>
            <div>
              <dt class="text-slate-500">Last seen</dt><dd>{format_dt(@player.last_seen_at)}</dd>
            </div>
            <div>
              <dt class="text-slate-500">Analytics opt-out</dt><dd>{@player.analytics_opt_out}</dd>
            </div>
          </dl>
          <button
            phx-click="delete"
            data-confirm="Delete or anonymize all data for this player?"
            class="mt-4 rounded-xl bg-rose-500/90 px-3 py-2 text-sm font-semibold text-white"
          >
            Delete player data
          </button>
        </section>

        <section class="rounded-2xl border border-white/10 bg-white/5 p-4 lg:col-span-2">
          <h2 class="text-sm font-semibold">Sessions</h2>
          <ul class="mt-3 space-y-2 text-sm">
            <li :for={session <- @sessions} class="flex justify-between text-slate-300">
              <.link
                navigate={~p"/dashboard/games/#{@current_game.slug}/sessions/#{session.session_id}"}
                class="text-cyan-300"
              >
                {session.session_id}
              </.link>
              <span class="text-slate-500">{session.event_count} events · {format_dt(
                session.last_event_at
              )}</span>
            </li>
          </ul>
        </section>
      </div>

      <section class="mt-6 rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">Events timeline</h2>
        <ol class="mt-4 space-y-3">
          <li :for={event <- @events} class="border-l border-cyan-400/40 pl-4">
            <p class="text-sm text-cyan-300">{event.name}</p>
            <p class="text-xs text-slate-500">
              {format_dt(event.time)} ·
              <.link
                :if={event.session_id}
                navigate={~p"/dashboard/games/#{@current_game.slug}/sessions/#{event.session_id}"}
                class="text-cyan-300"
              >
                {event.session_id}
              </.link>
            </p>
          </li>
        </ol>
      </section>
    </Layouts.app>
    """
  end

  defp os_label(player) do
    case {player.os_name, player.os_version} do
      {nil, nil} -> "—"
      {name, nil} -> name
      {nil, version} -> version
      {name, version} -> "#{name} #{version}"
    end
  end
end
