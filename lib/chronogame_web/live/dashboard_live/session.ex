defmodule ChronogameWeb.DashboardLive.Session do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Analytics.Payload
  alias Chronogame.Crashes.SessionLink
  alias Chronogame.Heatmaps
  alias Chronogame.Maps
  alias Chronogame.Replays
  alias Chronogame.Replays.Feed
  alias Chronogame.Replays.Retention
  alias Chronogame.Sessions

  @impl true
  def mount(%{"id" => session_id}, _session, socket) do
    session_id = URI.decode(session_id)

    case Sessions.session_detail(socket.assigns.current_game.id, session_id) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, "Session not found")
         |> push_navigate(to: ~p"/dashboard/games/#{socket.assigns.current_game.slug}/sessions")}

      detail ->
        replay = Replays.load_session_replay(socket.assigns.current_game.id, session_id, limit: 8)
        map = Maps.map_for_replay(socket.assigns.current_game.id, replay.map, replay.map_version)
        origin = replay.origin || detail.session.started_at

        crash_markers =
          SessionLink.crash_markers(
            socket.assigns.current_game.id,
            session_id,
            detail.summary.crashes,
            origin
          )

        sdk_warnings =
          SessionLink.sdk_warnings(
            socket.assigns.current_game.id,
            session_id,
            detail.summary.crashes,
            origin
          )

        objects = Heatmaps.list_object_positions(socket.assigns.current_game.id, replay.map)

        feed =
          Feed.entries(replay.frames,
            objects: objects,
            events: detail.events,
            crashes: crash_markers,
            sdk_warnings: sdk_warnings
          )

        {:ok,
         socket
         |> assign(:detail, detail)
         |> assign(:expanded_id, nil)
         |> assign(:playing, false)
         |> assign(:speed, 1)
         |> assign(:cursor, 0)
         |> assign(:play_ref, nil)
         |> assign(:view_mode, "player")
         |> assign(:replay, replay)
         |> assign(:replay_map, map)
         |> assign(:has_replay?, replay.has_replay?)
         |> assign(:crash_markers, crash_markers)
         |> assign(:sdk_warnings, sdk_warnings)
         |> assign(:replay_objects, objects)
         |> assign(:replay_feed, feed)
         |> assign(:seek_ms, 0)
         |> assign(:highlight_crash, nil)
         |> assign(:attempt_filter, nil)
         |> assign(:state_segments, state_segments(replay.frames))
         |> assign_pin_status()}
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    if socket.assigns[:detail] do
      socket =
        if params["t"] not in [nil, ""] or params["at"] not in [nil, ""] do
          maybe_seek(socket, params["t"], params["at"])
        else
          seek_ms = parse_seq(params["seek"] || 0)
          attempt = blank_to_nil(params["attempt"])
          crash = blank_to_nil(params["crash"])

          socket
          |> assign(:seek_ms, seek_ms)
          |> assign(:attempt_filter, attempt)
          |> assign(:highlight_crash, crash)
          |> maybe_seek_cursor(seek_ms)
          |> push_event("replay:seek", %{
            t: seek_ms,
            crash: crash,
            markers: socket.assigns.crash_markers
          })
        end

      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("toggle_keep", _params, socket) do
    game_id = socket.assigns.current_game.id
    session_id = socket.assigns.detail.session.session_id
    pinned? = not socket.assigns.pin_status.manual
    {:ok, _} = Retention.set_manual_pin(game_id, session_id, pinned?)
    {:noreply, assign_pin_status(socket)}
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    expanded = if socket.assigns.expanded_id == id, do: nil, else: id
    {:noreply, assign(socket, :expanded_id, expanded)}
  end

  def handle_event("play", _params, socket) do
    {:noreply, start_playback(socket)}
  end

  def handle_event("pause", _params, socket) do
    {:noreply, stop_playback(socket)}
  end

  def handle_event("speed", %{"speed" => speed}, socket) do
    {:noreply, assign(socket, :speed, parse_speed(speed))}
  end

  def handle_event("scrub", %{"cursor" => cursor}, socket) do
    index = parse_cursor(cursor, socket.assigns.detail.events)

    {:noreply,
     socket
     |> stop_playback()
     |> assign(:cursor, index)
     |> push_replay_time()}
  end

  def handle_event("replay_load", %{"after_seq" => after_seq}, socket) do
    replay =
      Replays.load_session_replay(
        socket.assigns.current_game.id,
        socket.assigns.detail.session.session_id,
        after_seq: parse_seq(after_seq),
        limit: 4
      )

    map =
      socket.assigns.replay_map ||
        Maps.map_for_replay(socket.assigns.current_game.id, replay.map, replay.map_version)

    objects =
      case socket.assigns.replay_objects do
        [] -> Heatmaps.list_object_positions(socket.assigns.current_game.id, replay.map)
        existing -> existing
      end

    feed =
      Feed.entries(replay.frames,
        objects: objects,
        events: socket.assigns.detail.events
      )

    {:noreply,
     socket
     |> assign(:replay_map, map)
     |> assign(:replay_objects, objects)
     |> push_event("replay:frames", %{
       frames: replay.frames,
       feed: feed,
       objects: objects,
       bounds: replay.bounds,
       viewport: replay.viewport,
       next_seq: replay.next_seq,
       done: replay.done?,
       map_url: map && Maps.image_url(map),
       map_name: map && (map.name || map.map_id),
       attempt_id: replay.chunks |> List.first() |> then(&(&1 && &1.attempt_id))
     })}
  end

  def handle_event("replay_jump", %{"t" => t}, socket) do
    t = parse_seq(t)
    events = socket.assigns.detail.events

    index =
      events
      |> Enum.with_index()
      |> Enum.reduce(0, fn {event, idx}, acc ->
        if (event.offset_ms || 0) <= t, do: idx, else: acc
      end)

    {:noreply,
     socket
     |> stop_playback()
     |> assign(:cursor, index)
     |> assign(:seek_ms, t)
     |> push_event("replay:seek", %{t: t, markers: socket.assigns.crash_markers})}
  end

  def handle_event("toggle_follow", _params, socket) do
    mode = if socket.assigns.view_mode == "player", do: "overview", else: "player"

    {:noreply,
     socket
     |> assign(:view_mode, mode)
     |> push_event("replay:mode", %{mode: mode})}
  end

  @impl true
  def handle_info(:tick, socket) do
    events = socket.assigns.detail.events
    next = socket.assigns.cursor + 1

    cond do
      not socket.assigns.playing ->
        {:noreply, socket}

      next >= length(events) ->
        {:noreply, stop_playback(assign(socket, :cursor, max(length(events) - 1, 0)))}

      true ->
        socket = socket |> assign(:cursor, next) |> push_replay_time()
        {:noreply, schedule_tick(socket)}
    end
  end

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
      page_title={"Session #{@detail.session.session_id}"}
    >
      <section
        :if={!@has_replay?}
        id="replay-missing"
        class="mt-4 rounded-2xl border border-amber-400/30 bg-amber-400/10 p-4 text-sm text-amber-100"
      >
        No replay is stored for this session. The event timeline below is shown instead.
      </section>

      <section
        :if={@has_replay?}
        id="replay-player"
        phx-hook="ReplayPlayer"
        phx-update="ignore"
        data-bounds={Jason.encode!(@replay.bounds || %{})}
        data-viewport={Jason.encode!(@replay.viewport || %{})}
        data-map-url={@replay_map && Maps.image_url(@replay_map)}
        data-map-name={(@replay_map && (@replay_map.name || @replay_map.map_id)) || @replay.map}
        data-map-id={@replay.map}
        data-attempt-id={@replay.chunks |> List.first() |> then(&(&1 && &1.attempt_id))}
        data-seek-ms={@seek_ms || 0}
        data-crash-markers={Jason.encode!(@crash_markers)}
        data-sdk-warnings={Jason.encode!(@sdk_warnings)}
        data-feed={Jason.encode!(@replay_feed)}
        data-objects={Jason.encode!(@replay_objects)}
        data-events={Jason.encode!(feed_events(@detail.events))}
        class="mt-4 -mx-4 rounded-2xl border border-white/10 bg-white/5 p-3 lg:-mx-6"
      >
        <div class="flex flex-wrap items-end justify-between gap-3">
          <div>
            <p class="text-xs uppercase tracking-[0.2em] text-cyan-300">Replay</p>
            <h3 id="replay-header-map" data-replay-map class="text-xl font-semibold text-white">
              {(@replay_map && (@replay_map.name || @replay_map.map_id)) || @replay.map ||
                "Unknown map"}
            </h3>
            <p class="mt-1 text-sm text-slate-400">
              Attempt
              <span data-replay-attempt>{@replay.chunks
              |> List.first()
              |> then(&(&1 && &1.attempt_id)) || "—"}</span>
              · Found <span data-replay-found>0</span>/<span data-replay-total>0</span>
              · Hints <span data-replay-hints>0</span>
            </p>
          </div>
          <p class="text-xs text-slate-500">
            {if @replay_map,
              do: "#{@replay_map.map_id} #{@replay_map.version}",
              else: "No map image; drawing a grid"}
          </p>
        </div>

        <div class="mt-4 grid min-w-0 gap-3 lg:grid-cols-[minmax(0,1fr)_11.5rem]">
          <div class="min-w-0">
            <canvas
              id="replay-canvas"
              width="1280"
              height="800"
              class="h-[72vh] min-h-[32rem] w-full max-w-full rounded-xl bg-[#0b1224]"
            ></canvas>
          </div>
          <aside class="flex h-[72vh] min-h-[32rem] min-w-0 flex-col overflow-hidden rounded-xl border border-white/10 bg-black/20">
            <div class="border-b border-white/10 px-3 py-2 text-sm font-semibold">What happened</div>
            <ol
              id="replay-feed"
              data-replay-feed
              class="flex-1 space-y-1 overflow-auto p-2 text-sm"
            >
            </ol>
          </aside>
        </div>
      </section>

      <section class="mt-4 -mx-4 rounded-2xl border border-white/10 bg-white/5 p-3 lg:-mx-6">
        <div class="relative mb-3 h-3 overflow-hidden rounded-full bg-black/30">
          <div class="flex h-3 overflow-hidden rounded-full">
            <div
              :for={segment <- @state_segments}
              class={segment_class(segment.screen)}
              style={"width: #{segment.width}%"}
              title={segment.screen}
            >
            </div>
          </div>
          <div
            :for={marker <- @crash_markers}
            id={"crash-marker-#{marker.event_id}"}
            class={[
              "absolute top-0 h-3 w-1.5 -translate-x-1/2 rounded-sm bg-rose-400",
              @highlight_crash == marker.event_id && "ring-2 ring-white"
            ]}
            style={"left: #{marker_left(marker, @crash_markers, @replay.frames)}%"}
            title={"Crash #{marker.title}"}
          >
          </div>
        </div>
        <div id="replay-timeline" class="relative mb-3 h-8">
          <div class="absolute inset-x-0 top-3 h-2 rounded-full bg-black/40"></div>
          <button
            :for={tick <- timeline_ticks(@replay_feed, @crash_markers, @replay.frames)}
            type="button"
            id={"replay-tick-#{tick.id}"}
            data-replay-tick={tick.t}
            data-replay-tick-label={tick.label}
            title={tick.label}
            class={[
              "absolute top-1 h-6 w-1.5 -translate-x-1/2 rounded-sm",
              tick_class(tick.kind)
            ]}
            style={"left: #{tick.left}%"}
          ></button>
        </div>
        <div
          id="replay-tick-tooltip"
          class="pointer-events-none fixed z-20 hidden rounded-lg bg-slate-950/95 px-2 py-1 text-xs text-slate-100 shadow-lg"
        >
        </div>
        <ul :if={@crash_markers != []} id="session-crash-markers" class="mb-3 space-y-1 text-xs">
          <li :for={marker <- @crash_markers} class="text-rose-300">
            Crash at +{format_offset_ms(marker.t_ms)} · {marker.title}
          </li>
        </ul>
        <ul :if={@sdk_warnings != []} id="session-sdk-warnings" class="mb-3 space-y-1 text-xs">
          <li :for={warning <- @sdk_warnings} class="text-slate-500">
            SDK warning at +{format_offset_ms(warning.t_ms)} · {warning.title}
          </li>
        </ul>
        <div class="flex flex-wrap items-center gap-3">
          <button
            id="replay-follow"
            phx-click="toggle_follow"
            class="rounded-xl bg-white/10 px-3 py-2 text-sm"
          >
            {if @view_mode == "overview", do: "Player view", else: "Overview"}
          </button>
          <button data-replay-jump="tap" class="rounded-xl bg-white/10 px-3 py-2 text-sm">Next tap</button>
          <button data-replay-jump="hint" class="rounded-xl bg-white/10 px-3 py-2 text-sm">Next hint</button>
          <button data-replay-jump="find" class="rounded-xl bg-white/10 px-3 py-2 text-sm">Next find</button>
          <button
            id="replay-skip-idle"
            type="button"
            data-replay-skip-idle
            class="rounded-xl bg-white/10 px-3 py-2 text-sm"
          >
            Skip idle
          </button>
          <button
            :if={!@playing}
            id="session-play"
            phx-click="play"
            class="rounded-xl bg-cyan-400 px-3 py-2 text-sm font-semibold text-slate-950"
          >
            Play
          </button>
          <button
            :if={@playing}
            id="session-pause"
            phx-click="pause"
            class="rounded-xl bg-white/10 px-3 py-2 text-sm font-semibold"
          >
            Pause
          </button>
          <form id="session-speed" phx-change="speed">
            <select
              name="speed"
              class="rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
            >
              <option value="0.5" selected={@speed == 0.5}>0.5x</option>
              <option value="1" selected={@speed == 1}>1x</option>
              <option value="2" selected={@speed == 2}>2x</option>
              <option value="4" selected={@speed == 4}>4x</option>
              <option value="8" selected={@speed == 8}>8x</option>
            </select>
          </form>
          <form id="session-scrub" phx-change="scrub" class="flex min-w-64 flex-1 items-center gap-2">
            <input
              type="range"
              name="cursor"
              min="0"
              max={max(length(@detail.events) - 1, 0)}
              value={@cursor}
              class="w-full"
            />
            <span class="text-xs text-slate-400">{@cursor + 1}/{length(@detail.events)}</span>
          </form>
        </div>
      </section>

      <section class="mt-4 rounded-2xl border border-white/10 bg-white/5 p-4">
        <div class="flex flex-wrap items-start justify-between gap-3">
          <div>
            <h2 class="text-sm font-semibold">Session {@detail.session.session_id}</h2>
            <p class="mt-1 text-sm text-slate-400">
              <%= if @detail.summary.player do %>
                <.link
                  navigate={
                    ~p"/dashboard/games/#{@current_game.slug}/players/#{@detail.summary.player.id}"
                  }
                  class="text-cyan-300"
                >
                  {@detail.summary.player.install_id}
                </.link>
              <% else %>
                anonymous
              <% end %>
              · {@detail.summary.platform || "unknown platform"} · {@detail.summary.app_version ||
                "unknown build"} · {@detail.summary.device_tier || "unknown device"}
            </p>
          </div>
          <div class="flex flex-col items-end gap-2">
            <p class="text-sm text-slate-400">
              {format_dt(@detail.summary.started_at)} → {format_dt(@detail.summary.ended_at)} · {format_duration_ms(
                @detail.summary.duration_ms
              )}
            </p>
            <button
              id="keep-for-investigation"
              type="button"
              phx-click="toggle_keep"
              class={[
                "rounded-xl px-3 py-2 text-sm",
                @pin_status.manual && "bg-cyan-400 font-semibold text-slate-950",
                !@pin_status.manual && "bg-white/10 text-slate-100"
              ]}
            >
              {if @pin_status.manual, do: "Stop keeping", else: "Keep for investigation"}
            </button>
            <p id="replay-retention-note" class="text-xs text-slate-500">
              {retention_note(@pin_status)}
            </p>
          </div>
        </div>

        <dl class="mt-4 grid gap-3 text-sm md:grid-cols-4">
          <.stat label="Events" value={@detail.summary.event_count} />
          <.stat label="Maps" value={Enum.join(@detail.summary.maps, ", ") || "—"} />
          <.stat label="Cases started" value={@detail.summary.cases_started} />
          <.stat label="Cases completed" value={@detail.summary.cases_completed} />
          <.stat label="Hints used" value={@detail.summary.hints_used} />
          <.stat label="Wrong taps" value={@detail.summary.wrong_taps} />
          <.stat label="Purchases" value={@detail.summary.purchases} />
          <.stat label="Ads" value={@detail.summary.ads} />
        </dl>

        <div class="mt-4 grid gap-4 md:grid-cols-2">
          <div>
            <h3 class="text-xs uppercase tracking-[0.2em] text-slate-500">Crashes</h3>
            <ul class="mt-2 space-y-1 text-sm">
              <li :for={crash <- real_crashes(@detail.summary.crashes)}>
                <.link
                  :if={crash.issue_id}
                  navigate={~p"/dashboard/games/#{@current_game.slug}/issues/#{crash.issue_id}"}
                  class="text-cyan-300"
                >
                  {crash_title(crash)}
                </.link>
              </li>
              <li :for={warning <- sdk_crash_warnings(@detail.summary.crashes)} class="text-slate-500">
                SDK warning · {crash_title(warning)}
              </li>
              <li :if={@detail.summary.crashes == []} class="text-slate-500">None</li>
            </ul>
          </div>
          <div>
            <h3 class="text-xs uppercase tracking-[0.2em] text-slate-500">Feedback</h3>
            <ul class="mt-2 space-y-1 text-sm">
              <li :for={entry <- @detail.summary.feedback} class="text-slate-300">
                <.link
                  navigate={~p"/dashboard/games/#{@current_game.slug}/feedback/#{entry.id}"}
                  class="text-cyan-300 hover:underline"
                >
                  {entry.kind || "feedback"} · {entry.rating || "—"} · {entry.body || "No comment"}
                </.link>
              </li>
              <li :if={@detail.summary.feedback == []} class="text-slate-500">None</li>
            </ul>
          </div>
        </div>
      </section>

      <div class="mt-4 space-y-4">
        <p :if={@attempt_filter} id="attempt-filter-banner" class="text-sm text-cyan-200">
          Showing attempt {@attempt_filter}
        </p>
        <p
          :if={@attempt_filter && visible_groups(@detail.groups, @attempt_filter) == []}
          id="attempt-filter-empty"
          class="text-sm text-slate-500"
        >
          No events in this session are tagged with that attempt.
        </p>
        <section
          :for={group <- visible_groups(@detail.groups, @attempt_filter)}
          id={group.attempt_id && "attempt-#{group.attempt_id}"}
          class="rounded-2xl border border-white/10 bg-white/5 p-4"
        >
          <div class="flex flex-wrap items-center justify-between gap-2">
            <h3 class="text-sm font-semibold">
              {group_title(group)}
            </h3>
            <p class="text-xs text-slate-400">
              {format_duration_ms(group.duration_ms)} · {group.finds} finds · {group.hints} hints
              <span :if={group.stars}> · {group.stars} stars</span>
            </p>
          </div>
          <ol class="mt-3 space-y-2">
            <li
              :for={event <- group.events}
              id={"session-event-#{event.event_id}"}
              class={[
                "rounded-xl border px-3 py-2",
                current_event?(@detail.events, @cursor, event) && "border-cyan-400 bg-cyan-400/10",
                !current_event?(@detail.events, @cursor, event) && "border-white/5"
              ]}
            >
              <button
                type="button"
                phx-click="toggle"
                phx-value-id={event.event_id}
                class="flex w-full items-start justify-between gap-3 text-left"
              >
                <div>
                  <p class="text-sm text-cyan-300">{event.name}</p>
                  <p class="text-xs text-slate-400">{Payload.summarize(event)}</p>
                </div>
                <p class="text-xs text-slate-500">
                  +{format_offset_ms(event.offset_ms)} · gap {format_offset_ms(event.gap_ms)}
                </p>
              </button>
              <pre
                :if={@expanded_id == to_string(event.event_id)}
                class="mt-2 overflow-x-auto rounded-lg bg-black/30 p-2 text-xs text-slate-300"
              >{Payload.pretty(event.payload)}</pre>
            </li>
          </ol>
        </section>
      </div>
    </Layouts.app>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true

  defp stat(assigns) do
    ~H"""
    <div>
      <dt class="text-slate-500">{@label}</dt>
      <dd class="text-slate-100">{@value}</dd>
    </div>
    """
  end

  defp start_playback(socket) do
    socket
    |> assign(:playing, true)
    |> schedule_tick()
  end

  defp stop_playback(socket) do
    if ref = socket.assigns.play_ref, do: Process.cancel_timer(ref)
    assign(socket, playing: false, play_ref: nil)
  end

  defp schedule_tick(socket) do
    events = socket.assigns.detail.events
    next = socket.assigns.cursor + 1

    if next < length(events) do
      gap = Enum.at(events, next).gap_ms
      delay = max(div(gap, socket.assigns.speed), 150)
      ref = Process.send_after(self(), :tick, delay)
      assign(socket, :play_ref, ref)
    else
      assign(socket, :playing, false)
    end
  end

  defp current_event?(events, cursor, event) do
    case Enum.at(events, cursor) do
      %{event_id: id} -> id == event.event_id
      _ -> false
    end
  end

  defp group_title(%{attempt_id: nil, map: nil}), do: "Session events"

  defp group_title(%{attempt_id: attempt_id, map: map}),
    do: "Case #{attempt_id || "—"} · #{map || "unknown map"}"

  defp crash_title(%{issue: %{title: title}}) when is_binary(title), do: title
  defp crash_title(%{message: message}) when is_binary(message) and message != "", do: message
  defp crash_title(crash), do: crash.event_id

  defp real_crashes(crashes), do: Enum.reject(crashes, &SessionLink.sdk_noise?/1)
  defp sdk_crash_warnings(crashes), do: Enum.filter(crashes, &SessionLink.sdk_noise?/1)

  defp parse_speed("0.5"), do: 0.5
  defp parse_speed(speed) when speed in ["1", "2", "4", "8"], do: String.to_integer(speed)
  defp parse_speed(_), do: 1

  defp push_replay_time(socket) do
    event = Enum.at(socket.assigns.detail.events, socket.assigns.cursor)
    t = (event && event.offset_ms) || 0
    push_event(socket, "replay:time", %{t: t})
  end

  defp state_segments(frames) do
    states = Enum.filter(frames, &((&1["k"] || &1[:k]) == "state"))

    if states == [] do
      []
    else
      max_t = frames |> Enum.map(&(&1["t"] || &1[:t] || 0)) |> Enum.max(fn -> 1 end) |> max(1)

      states
      |> Enum.with_index()
      |> Enum.map(fn {frame, index} ->
        start_t = frame["t"] || frame[:t] || 0
        next = Enum.at(states, index + 1)
        end_t = (next && (next["t"] || next[:t])) || max_t

        %{
          screen: frame["screen"] || frame[:screen] || "case",
          width: max((end_t - start_t) / max_t * 100, 2)
        }
      end)
    end
  end

  defp segment_class("menu"), do: "bg-slate-500"
  defp segment_class("level_select"), do: "bg-indigo-400"
  defp segment_class("case"), do: "bg-cyan-400"
  defp segment_class("results"), do: "bg-emerald-400"
  defp segment_class("pause"), do: "bg-amber-400"
  defp segment_class(_), do: "bg-slate-600"

  defp parse_seq(value) when is_integer(value), do: value

  defp parse_seq(value) do
    case Integer.parse(to_string(value)) do
      {n, _} -> n
      :error -> 0
    end
  end

  defp parse_cursor(cursor, events) do
    max_index = max(length(events) - 1, 0)

    case Integer.parse(to_string(cursor)) do
      {n, _} -> n |> max(0) |> min(max_index)
      :error -> 0
    end
  end

  defp maybe_seek_cursor(socket, seek_ms) when seek_ms > 0 do
    events = socket.assigns.detail.events

    index =
      events
      |> Enum.with_index()
      |> Enum.find_value(0, fn {event, idx} -> if event.offset_ms >= seek_ms, do: idx end)

    assign(socket, :cursor, index)
  end

  defp maybe_seek_cursor(socket, _), do: socket

  defp maybe_seek(socket, t, at) when t in [nil, ""] and at in [nil, ""], do: socket

  defp maybe_seek(socket, t, at) do
    seek_ms = parse_seq(t || 0)
    events = socket.assigns.detail.events
    target = parse_seek_at(at)

    index =
      if target do
        events
        |> Enum.with_index()
        |> Enum.min_by(
          fn {event, _idx} -> abs(DateTime.diff(event.time, target, :millisecond)) end,
          fn -> {nil, 0} end
        )
        |> elem(1)
      else
        events
        |> Enum.with_index()
        |> Enum.reduce(0, fn {event, idx}, acc ->
          if (event.offset_ms || 0) <= seek_ms, do: idx, else: acc
        end)
      end

    socket
    |> stop_playback()
    |> assign(:cursor, index)
    |> assign(:seek_ms, seek_ms)
    |> push_event("replay:seek", %{
      t: seek_ms,
      markers: socket.assigns.crash_markers
    })
  end

  defp parse_seek_at(nil), do: nil
  defp parse_seek_at(""), do: nil

  defp parse_seek_at(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _} -> dt
      _ -> nil
    end
  end

  defp visible_groups(groups, nil), do: groups
  defp visible_groups(groups, ""), do: groups

  defp visible_groups(groups, attempt_id) do
    Enum.filter(groups, &(&1.attempt_id == attempt_id))
  end

  defp marker_left(marker, markers, frames) do
    max_t =
      [marker.t_ms | Enum.map(markers, & &1.t_ms) ++ Enum.map(frames, &(&1["t"] || 0))]
      |> Enum.max(fn -> 1 end)
      |> max(1)

    min(marker.t_ms / max_t * 100, 100)
  end

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp feed_events(events) do
    Enum.map(events, fn event ->
      %{
        name: event.name,
        offset_ms: event.offset_ms,
        payload: event.payload
      }
    end)
  end

  defp timeline_ticks(feed, crash_markers, frames) do
    max_t =
      [
        0
        | Enum.map(feed, & &1.t) ++
            Enum.map(crash_markers, & &1.t_ms) ++ Enum.map(frames, &(&1["t"] || 0))
      ]
      |> Enum.max()
      |> max(1)

    feed
    |> Enum.filter(&(&1.kind in ["found", "hint", "ui", "crash", "tap"]))
    |> Enum.map(fn entry ->
      %{
        id: entry.id,
        t: entry.t,
        kind: entry.kind,
        label: entry.label,
        left: min(entry.t / max_t * 100, 100)
      }
    end)
  end

  defp tick_class("found"), do: "bg-emerald-400"
  defp tick_class("hint"), do: "bg-amber-300"
  defp tick_class("ui"), do: "bg-sky-400"
  defp tick_class("crash"), do: "bg-rose-400"
  defp tick_class("tap"), do: "bg-slate-400"
  defp tick_class(_), do: "bg-slate-500"

  defp assign_pin_status(socket) do
    session_id = socket.assigns.detail.session.session_id
    assign(socket, :pin_status, Retention.pin_status(socket.assigns.current_game.id, session_id))
  end

  defp retention_note(%{crash: true}),
    do: "Kept #{Retention.pinned_retention_days()} days because a crash links to this session."

  defp retention_note(%{bug: true}),
    do:
      "Kept #{Retention.pinned_retention_days()} days because a bug report links to this session."

  defp retention_note(%{manual: true}),
    do: "Kept #{Retention.pinned_retention_days()} days for investigation."

  defp retention_note(_),
    do: "Raw replay chunks are deleted after #{Retention.retention_days()} days."
end
