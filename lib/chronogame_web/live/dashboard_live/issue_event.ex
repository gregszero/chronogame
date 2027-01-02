defmodule ChronogameWeb.DashboardLive.IssueEvent do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Crashes
  alias ChronogameWeb.SessionLinks

  @impl true
  def mount(%{"issue_id" => issue_id, "event_id" => event_id}, _session, socket) do
    {:ok, load(socket, issue_id, event_id)}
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
      page_title={"Crash #{@event.event_id}"}
    >
      <div class="flex flex-wrap items-center gap-2">
        <.link
          navigate={~p"/dashboard/games/#{@current_game.slug}/issues/#{@issue.id}"}
          class="rounded-xl bg-white/10 px-3 py-2 text-sm"
        >
          Back to issue
        </.link>
        <.link
          :if={@replay_target.session_id}
          id="open-replay"
          navigate={
            SessionLinks.replay_path(@current_game.slug, @replay_target.session_id,
              seek_ms: @replay_target.seek_ms,
              crash: @event.event_id
            )
          }
          class="rounded-xl bg-cyan-400 px-3 py-2 text-sm font-semibold text-slate-950 transition hover:bg-cyan-300"
        >
          Open replay
        </.link>
        <span
          :if={is_nil(@replay_target.session_id) or @replay_target.session_id == ""}
          id="open-replay-missing"
          class="rounded-xl border border-white/10 px-3 py-2 text-sm text-slate-500"
        >
          No session linked
        </span>
      </div>

      <section class="mt-4 rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">{@issue.title}</h2>
        <p class="mt-1 text-sm text-slate-400">{@event.message}</p>
        <dl class="mt-4 grid gap-3 text-sm md:grid-cols-3">
          <div>
            <dt class="text-slate-500">Occurred</dt>
            <dd>{format_dt(@event.occurred_at)}</dd>
          </div>
          <div>
            <dt class="text-slate-500">Player</dt>
            <dd>
              <%= if @event.player do %>
                <.link
                  navigate={~p"/dashboard/games/#{@current_game.slug}/players/#{@event.player.id}"}
                  class="text-cyan-300"
                >
                  {@event.player.install_id}
                </.link>
              <% else %>
                —
              <% end %>
            </dd>
          </div>
          <div>
            <dt class="text-slate-500">Session</dt>
            <dd>
              <.link
                :if={@event.session_id}
                id="issue-event-session"
                navigate={~p"/dashboard/games/#{@current_game.slug}/sessions/#{@event.session_id}"}
                class="text-cyan-300"
              >
                {@event.session_id}
              </.link>
              <span :if={is_nil(@event.session_id) or @event.session_id == ""}>—</span>
            </dd>
          </div>
          <div>
            <dt class="text-slate-500">Attempt</dt>
            <dd>
              <.link
                :if={@event.attempt_id && @event.session_id}
                id="issue-event-attempt"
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
              <span :if={@event.attempt_id && is_nil(@event.session_id)}>{@event.attempt_id}</span>
              <span :if={is_nil(@event.attempt_id) or @event.attempt_id == ""}>—</span>
            </dd>
          </div>
          <div>
            <dt class="text-slate-500">Replay</dt>
            <dd id="issue-event-replay-status">
              <%= cond do %>
                <% @replay_target.has_replay? -> %>
                  Stored · seek {format_offset_ms(@replay_target.seek_ms)}
                <% @replay_target.session_id -> %>
                  No replay stored; session timeline will open instead
                <% true -> %>
                  Unlinked
              <% end %>
            </dd>
          </div>
          <div>
            <dt class="text-slate-500">Link source</dt>
            <dd>{@event.session_link_source || "—"}</dd>
          </div>
        </dl>
      </section>

      <div class="mt-4 grid gap-4 lg:grid-cols-2">
        <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <h2 class="text-sm font-semibold">Stack trace</h2>
          <ol class="mt-3 space-y-2 font-mono text-xs">
            <li :for={frame <- @frames} class="rounded-lg bg-black/30 px-3 py-2">
              <span class="text-cyan-300">{frame["function"] || "?"}</span>
              <span class="text-slate-500">{frame["filename"] || frame["module"]}</span>
              <span :if={frame["lineno"]} class="text-slate-400">:{frame["lineno"]}</span>
            </li>
          </ol>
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

  defp load(socket, issue_id, event_id) do
    issue = Crashes.get_issue!(socket.assigns.current_game.id, issue_id)
    event = Crashes.get_issue_event!(issue.id, event_id)
    payload = event.payload || %{}

    assign(socket,
      issue: issue,
      event: event,
      replay_target: Crashes.replay_target(event),
      frames: Crashes.stack_frames(payload),
      tags: Crashes.tags(payload)
    )
  end
end
