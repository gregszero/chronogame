defmodule ChronogameWeb.DashboardLive.Issue do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Crashes

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    {:ok, load(socket, id)}
  end

  @impl true
  def handle_event("resolve", _params, socket) do
    {:ok, issue} = Crashes.set_status(socket.assigns.issue, "resolved")
    {:noreply, assign(socket, :issue, issue)}
  end

  def handle_event("ignore", _params, socket) do
    {:ok, issue} = Crashes.set_status(socket.assigns.issue, "ignored")
    {:noreply, assign(socket, :issue, issue)}
  end

  def handle_event("reopen", _params, socket) do
    {:ok, issue} = Crashes.set_status(socket.assigns.issue, "unresolved")
    {:noreply, assign(socket, :issue, issue)}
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
      page_title={@issue.title}
    >
      <div class="flex flex-wrap gap-2">
        <button
          phx-click="resolve"
          class="rounded-xl bg-emerald-400 px-3 py-2 text-sm font-semibold text-slate-950"
        >Resolve</button>
        <button phx-click="ignore" class="rounded-xl bg-white/10 px-3 py-2 text-sm">Ignore</button>
        <button phx-click="reopen" class="rounded-xl bg-white/10 px-3 py-2 text-sm">Reopen</button>
        <span class="rounded-xl border border-white/10 px-3 py-2 text-sm text-slate-300">{@issue.status}</span>
      </div>

      <div class="mt-4 grid gap-4 lg:grid-cols-3">
        <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <h2 class="text-sm font-semibold">Summary</h2>
          <dl class="mt-3 space-y-2 text-sm text-slate-300">
            <div>
              <dt class="text-slate-500">Events</dt><dd>{@issue.event_count}</dd>
            </div>
            <div>
              <dt class="text-slate-500">Users</dt><dd>{@issue.user_count}</dd>
            </div>
            <div>
              <dt class="text-slate-500">Release</dt><dd>{@issue.last_release || "—"}</dd>
            </div>
            <div>
              <dt class="text-slate-500">First seen</dt><dd>{format_dt(@issue.first_seen_at)}</dd>
            </div>
            <div>
              <dt class="text-slate-500">Last seen</dt><dd>{format_dt(@issue.last_seen_at)}</dd>
            </div>
            <div :if={@event && @event.player}>
              <dt class="text-slate-500">Player</dt>
              <dd>
                <.link
                  navigate={~p"/dashboard/games/#{@current_game.slug}/players/#{@event.player.id}"}
                  class="text-cyan-300"
                >
                  {@event.player.install_id}
                </.link>
              </dd>
            </div>
            <div :if={@event}>
              <dt class="text-slate-500">Session</dt>
              <dd>
                <.link
                  :if={@event.session_id}
                  navigate={~p"/dashboard/games/#{@current_game.slug}/sessions/#{@event.session_id}"}
                  class="text-cyan-300"
                >
                  {@event.session_id}
                </.link>
                <span :if={is_nil(@event.session_id) or @event.session_id == ""}>—</span>
              </dd>
            </div>
          </dl>
        </section>

        <section class="rounded-2xl border border-white/10 bg-white/5 p-4 lg:col-span-2">
          <h2 class="text-sm font-semibold">Stack trace</h2>
          <ol class="mt-3 space-y-2 font-mono text-xs">
            <li :for={frame <- @frames} class="rounded-lg bg-black/30 px-3 py-2">
              <span class="text-cyan-300">{frame["function"] || "?"}</span>
              <span class="text-slate-500">{frame["filename"] || frame["module"]}</span>
              <span :if={frame["lineno"]} class="text-slate-400">:{frame["lineno"]}</span>
            </li>
          </ol>
        </section>
      </div>

      <div class="mt-4 grid gap-4 lg:grid-cols-2">
        <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <h2 class="text-sm font-semibold">Breadcrumbs</h2>
          <ul class="mt-3 space-y-2 text-sm text-slate-300">
            <li :for={crumb <- @breadcrumbs}>
              <span class="text-slate-500">{crumb["category"] || crumb["type"]}</span>
              {crumb["message"]}
            </li>
          </ul>
        </section>
        <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <h2 class="text-sm font-semibold">Tags</h2>
          <dl class="mt-3 grid grid-cols-2 gap-2 text-sm">
            <div :for={{k, v} <- @tags}>
              <dt class="text-slate-500">{k}</dt>
              <dd>{v}</dd>
            </div>
          </dl>
        </section>
      </div>
    </Layouts.app>
    """
  end

  defp load(socket, id) do
    issue = Crashes.get_issue!(socket.assigns.current_game.id, id)
    event = Crashes.latest_event(issue.id)
    payload = (event && event.payload) || %{}

    assign(socket,
      issue: issue,
      event: event,
      frames: Crashes.stack_frames(payload),
      breadcrumbs: Crashes.breadcrumbs(payload),
      tags: Crashes.tags(payload)
    )
  end
end
