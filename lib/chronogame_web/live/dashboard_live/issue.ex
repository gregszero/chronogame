defmodule ChronogameWeb.DashboardLive.Issue do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Crashes
  alias ChronogameWeb.SessionLinks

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
      current_path={assigns[:current_path]}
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
        <.open_replay_button
          :if={@event}
          id="open-replay"
          game_slug={@current_game.slug}
          target={@replay_target}
        />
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
            <div :if={@event}>
              <dt class="text-slate-500">Attempt</dt>
              <dd>
                <.link
                  :if={@event.attempt_id && @event.session_id}
                  id="issue-attempt-link"
                  navigate={
                    SessionLinks.attempt_path(
                      @current_game.slug,
                      @event.session_id,
                      @event.attempt_id
                    )
                  }
                  class="text-cyan-300"
                >
                  {@event.attempt_id}
                </.link>
                <span :if={is_nil(@event.attempt_id) or @event.attempt_id == ""}>—</span>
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

      <section class="mt-4 rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">Affected sessions with replays</h2>
        <ul id="issue-replay-sessions" class="mt-3 space-y-2 text-sm">
          <li
            :for={row <- @replay_sessions}
            id={"issue-replay-session-#{row.session_id}"}
            class="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-white/5 px-3 py-2"
          >
            <div>
              <.link
                navigate={
                  SessionLinks.replay_path(@current_game.slug, row.session_id,
                    seek_ms: replay_seek(row.latest_crash),
                    crash: row.latest_crash.event_id
                  )
                }
                class="text-cyan-300"
              >
                {row.session_id}
              </.link>
              <p class="text-xs text-slate-500">
                {row.crash_count} crash{if row.crash_count == 1, do: "", else: "es"} · {format_dt(
                  row.latest_crash.occurred_at
                )}
              </p>
            </div>
            <.link
              navigate={
                ~p"/dashboard/games/#{@current_game.slug}/issues/#{@issue.id}/events/#{row.latest_crash.event_id}"
              }
              class="text-xs text-slate-400 hover:text-cyan-300"
            >
              Latest event
            </.link>
          </li>
          <li :if={@replay_sessions == []} class="text-slate-500">
            No linked sessions have a stored replay yet.
          </li>
        </ul>
      </section>

      <section class="mt-4 rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">Recent events</h2>
        <ul id="issue-events" class="mt-3 space-y-2 text-sm">
          <li
            :for={event <- @events}
            class="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-white/5 px-3 py-2"
          >
            <.link
              navigate={
                ~p"/dashboard/games/#{@current_game.slug}/issues/#{@issue.id}/events/#{event.event_id}"
              }
              class="text-cyan-300"
            >
              {event.event_id}
            </.link>
            <span class="text-xs text-slate-500">{format_dt(event.occurred_at)}</span>
          </li>
        </ul>
      </section>
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :game_slug, :string, required: true
  attr :target, :map, required: true

  defp open_replay_button(assigns) do
    ~H"""
    <.link
      :if={@target && @target.session_id}
      id={@id}
      navigate={
        SessionLinks.replay_path(@game_slug, @target.session_id,
          seek_ms: @target.seek_ms,
          crash: @target.crash.event_id
        )
      }
      class="rounded-xl bg-cyan-400 px-3 py-2 text-sm font-semibold text-slate-950 transition hover:bg-cyan-300"
    >
      Open replay
    </.link>
    <span
      :if={!@target || is_nil(@target.session_id) || @target.session_id == ""}
      id={"#{@id}-missing"}
      class="rounded-xl border border-white/10 px-3 py-2 text-sm text-slate-500"
    >
      No session linked
    </span>
    """
  end

  defp load(socket, id) do
    issue = Crashes.get_issue!(socket.assigns.current_game.id, id)
    event = Crashes.latest_event(issue.id)
    payload = (event && event.payload) || %{}
    events = Crashes.list_issue_events(issue.id)

    replay_sessions =
      Crashes.list_issue_replay_sessions(socket.assigns.current_game.id, issue.id)
      |> Enum.filter(& &1.has_replay?)

    assign(socket,
      issue: issue,
      event: event,
      events: events,
      replay_target: event && Crashes.replay_target(event),
      replay_sessions: replay_sessions,
      frames: Crashes.stack_frames(payload),
      breadcrumbs: Crashes.breadcrumbs(payload),
      tags: Crashes.tags(payload)
    )
  end

  defp replay_seek(crash) do
    Crashes.replay_target(crash).seek_ms
  end
end
