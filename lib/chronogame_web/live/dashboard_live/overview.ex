defmodule ChronogameWeb.DashboardLive.Overview do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.{Analytics, Crashes, Feedback, Players}

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Chronogame.PubSub, "dashboard:all")

      if socket.assigns.current_game,
        do:
          Phoenix.PubSub.subscribe(
            Chronogame.PubSub,
            "dashboard:#{socket.assigns.current_game.id}"
          )

      :timer.send_interval(5_000, self(), :tick)
    end

    {:ok, load(socket)}
  end

  @impl true
  def handle_info(:tick, socket), do: {:noreply, load(socket)}
  def handle_info({:metrics_tick, _}, socket), do: {:noreply, load(socket)}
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
      page_title="Overview"
    >
      <div class="grid gap-4 md:grid-cols-2 xl:grid-cols-4">
        <.stat_card label="Events / min" value={@epm} hint="Last 60 seconds" />
        <.stat_card label="Active players" value={@active.players} hint="Seen in the last 5 minutes" />
        <.stat_card label="DAU" value={@dau} hint={"WAU #{@wau} · MAU #{@mau}"} />
        <.stat_card
          label="Sessions today"
          value={@sessions}
          hint={"D1 #{@retention.d1.rate}% · D7 #{@retention.d7.rate}%"}
        />
      </div>

      <div class="mt-6 grid gap-4 xl:grid-cols-2">
        <.bar_chart title="Events per hour" series={@hourly} />
        <.bar_chart title="Daily active players" series={@dau_series} />
      </div>

      <section
        id="feedback-overview-counts"
        class="mt-6 rounded-2xl border border-white/10 bg-white/5 p-4"
      >
        <div class="flex items-center justify-between gap-3">
          <h2 class="text-sm font-semibold">Feedback inbox</h2>
          <.link
            :if={@current_game}
            navigate={~p"/dashboard/games/#{@current_game.slug}/feedback"}
            class="text-xs text-cyan-300"
          >
            Open inbox
          </.link>
        </div>
        <div class="mt-4 grid gap-3 md:grid-cols-2 xl:grid-cols-4">
          <div :for={row <- @feedback_counts} class="rounded-xl border border-white/10 p-3">
            <p class="text-xs uppercase tracking-[0.2em] text-slate-500">{row.kind}</p>
            <p class="mt-1 text-2xl font-semibold">{row.total}</p>
            <ul class="mt-2 space-y-1 text-xs text-slate-400">
              <li :for={status_row <- row.statuses} class="flex justify-between">
                <span>{String.replace(status_row.status, "_", " ")}</span>
                <span>{status_row.count}</span>
              </li>
            </ul>
          </div>
        </div>
      </section>

      <div class="mt-6 grid gap-4 xl:grid-cols-3">
        <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <h2 class="text-sm font-semibold">Top events</h2>
          <ul class="mt-3 space-y-2 text-sm">
            <li :for={row <- @top_events} class="flex justify-between text-slate-300">
              <span>{row.name}</span>
              <span class="text-cyan-300">{row.count}</span>
            </li>
          </ul>
        </section>

        <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <h2 class="text-sm font-semibold">New crashes</h2>
          <ul class="mt-3 space-y-2 text-sm">
            <li :for={issue <- @issues}>
              <.link
                :if={issue.game}
                navigate={~p"/dashboard/games/#{issue.game.slug}/issues/#{issue.id}"}
                class="block rounded-lg px-2 py-1 hover:bg-white/5"
              >
                <p class="text-slate-100">{issue.title}</p>
                <p class="text-xs text-slate-500">{issue.event_count} events · {issue.status}</p>
              </.link>
            </li>
          </ul>
        </section>

        <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <h2 class="text-sm font-semibold">Latest feedback</h2>
          <ul class="mt-3 space-y-2 text-sm">
            <li :for={entry <- @feedback} class="rounded-lg px-2 py-1">
              <.link
                :if={entry.game}
                navigate={~p"/dashboard/games/#{entry.game.slug}/feedback/#{entry.id}"}
                class="block hover:bg-white/5"
              >
                <p class="text-slate-100">{entry.body || "No comment"}</p>
                <p class="text-xs text-slate-500">
                  {entry.game.name} · {entry.kind || "feedback"} · {entry.status || "new"} · rating {entry.rating ||
                    "—"}
                </p>
              </.link>
            </li>
          </ul>
        </section>
      </div>
    </Layouts.app>
    """
  end

  defp load(socket) do
    game_id = socket.assigns.current_game && socket.assigns.current_game.id
    live = Chronogame.LiveActivity.snapshot(game_id)
    db_active = Players.active_counts(game_id)

    assign(socket,
      epm: Analytics.events_per_minute(game_id),
      active: %{
        players: max(live.players, db_active.players),
        sessions: max(live.sessions, db_active.sessions)
      },
      dau: Analytics.dau(game_id),
      wau: Analytics.wau(game_id),
      mau: Analytics.mau(game_id),
      sessions: Analytics.session_count(game_id, 1),
      retention: Analytics.retention(game_id),
      hourly: Analytics.hourly_series(game_id),
      dau_series: Analytics.dau_series(game_id),
      top_events: Analytics.top_events(game_id),
      issues: Crashes.list_recent_issues(game_id),
      feedback: Feedback.list_recent(game_id),
      feedback_counts: feedback_count_rows(game_id)
    )
  end

  defp feedback_count_rows(game_id) do
    counts = Feedback.counts_by_kind_status(game_id)

    Enum.map(Feedback.kinds(), fn kind ->
      data = counts[kind]

      %{
        kind: kind,
        total: data.total,
        statuses:
          Enum.map(Feedback.statuses_for(kind), fn status ->
            %{status: status, count: data.statuses[status]}
          end)
      }
    end)
  end
end
