defmodule ChronogameWeb.DashboardLive.Performance do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Performance

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:hours, 24 * 7)
     |> assign(:app_version, "")
     |> assign(:device_tier, "")
     |> assign(:map_id, "")
     |> assign(:map_options, [])
     |> load()}
  end

  @impl true
  def handle_event("filter", params, socket) do
    {:noreply,
     socket
     |> assign(:hours, parse_hours(params["hours"]))
     |> assign(:app_version, params["app_version"] || "")
     |> assign(:device_tier, params["device_tier"] || "")
     |> assign(:map_id, params["map_id"] || "")
     |> load()}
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
      page_title="Performance"
    >
      <div class="min-w-0 max-w-full overflow-x-hidden">
        <form
          id="perf-filters"
          phx-change="filter"
          class="mb-6 grid gap-3 sm:grid-cols-2 xl:grid-cols-4"
        >
          <label class="text-xs text-slate-400">
            Window
            <select
              name="hours"
              class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
            >
              <option value="24" selected={@hours == 24}>Last 24 hours</option>
              <option value="168" selected={@hours == 168}>Last 7 days</option>
              <option value="720" selected={@hours == 720}>Last 30 days</option>
            </select>
          </label>
          <label class="text-xs text-slate-400">
            App version
            <select
              name="app_version"
              class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
            >
              <option value="">All versions</option>
              <option
                :for={version <- @data.versions}
                value={version}
                selected={@app_version == version}
              >
                {version}
              </option>
            </select>
          </label>
          <label class="text-xs text-slate-400">
            Device tier
            <select
              name="device_tier"
              class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
            >
              <option value="">All tiers</option>
              <option value="low" selected={@device_tier == "low"}>low</option>
              <option value="mid" selected={@device_tier == "mid"}>mid</option>
              <option value="high" selected={@device_tier == "high"}>high</option>
            </select>
          </label>
          <label class="text-xs text-slate-400">
            Map
            <select
              name="map_id"
              class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
            >
              <option value="">All maps</option>
              <option :for={map_id <- @map_options} value={map_id} selected={@map_id == map_id}>
                {map_id}
              </option>
            </select>
          </label>
        </form>

        <div id="perf-kpis" class="grid min-w-0 gap-4 sm:grid-cols-2 xl:grid-cols-5">
          <.stat_card
            label="Median FPS"
            value={fmt(@data.kpis.median_fps)}
            hint={sample_hint(@data.kpis.sample_count)}
          />
          <.stat_card
            label="Sessions < 30 FPS"
            value={"#{fmt(@data.kpis.pct_sessions_below_30)}%"}
            hint={"#{@data.kpis.session_count} sessions"}
          />
          <.stat_card
            label="p95 cold start"
            value={ms(@data.kpis.p95_cold_start_ms)}
            hint="App launch to first frame"
          />
          <.stat_card
            label="p95 map load"
            value={ms(@data.kpis.p95_map_load_ms)}
            hint="Scene / map ready"
          />
          <.stat_card
            label="Peak memory"
            value={mb(@data.kpis.peak_memory_mb)}
            hint="Max static or video MB"
          />
        </div>

        <section
          id="perf-regressions"
          class="mt-6 min-w-0 rounded-2xl border border-white/10 bg-white/5 p-4"
        >
          <div class="flex items-center justify-between gap-3">
            <h2 class="text-sm font-semibold">Version regression</h2>
            <p class="text-xs text-slate-500">
              <%= if @data.regressions.current && @data.regressions.previous do %>
                {@data.regressions.current} vs {@data.regressions.previous}
              <% else %>
                Need two app versions in this window
              <% end %>
            </p>
          </div>
          <div class="mt-3 overflow-x-auto rounded-xl border border-white/10">
            <table class="min-w-full text-sm">
              <thead class="bg-white/5 text-left text-slate-400">
                <tr>
                  <th class="px-4 py-2">Metric</th>
                  <th class="px-4 py-2">Previous</th>
                  <th class="px-4 py-2">Current</th>
                  <th class="px-4 py-2">Delta</th>
                  <th class="px-4 py-2">Status</th>
                </tr>
              </thead>
              <tbody>
                <tr :for={flag <- @data.regressions.flags} class="border-t border-white/5">
                  <td class="px-4 py-2">{flag.label}</td>
                  <td class="px-4 py-2 text-slate-300">{fmt(flag.previous)}</td>
                  <td class="px-4 py-2 text-slate-300">{fmt(flag.current)}</td>
                  <td class="px-4 py-2">{fmt(flag.delta)}</td>
                  <td class="px-4 py-2">
                    <span class={[
                      "rounded-full px-2 py-0.5 text-xs",
                      if(flag.degraded?,
                        do: "bg-rose-500/20 text-rose-200",
                        else: "bg-emerald-500/20 text-emerald-200"
                      )
                    ]}>
                      {if flag.degraded?, do: "degraded", else: "stable"}
                    </span>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
          <p :if={@data.regressions.flags == []} class="mt-3 text-sm text-slate-500">
            No version comparison yet.
          </p>
        </section>

        <div class="mt-6 grid min-w-0 gap-4 xl:grid-cols-2">
          <div class="min-w-0">
            <.bar_chart title="Average FPS per hour" series={@data.hourly_fps} />
          </div>
          <section id="perf-maps" class="min-w-0 rounded-2xl border border-white/10 bg-white/5 p-4">
            <h2 class="text-sm font-semibold">Maps by load and FPS</h2>
            <p class="mt-1 text-xs text-slate-500">
              Heavier maps show higher p95 load and lower FPS.
            </p>
            <div class="mt-3 overflow-x-auto rounded-xl border border-white/10">
              <table class="min-w-full text-sm">
                <thead class="bg-white/5 text-left text-slate-400">
                  <tr>
                    <th class="px-3 py-2">Map</th>
                    <th class="px-3 py-2">Median FPS</th>
                    <th class="px-3 py-2">p95 load</th>
                    <th class="px-3 py-2">Jank</th>
                    <th class="px-3 py-2">Peak MB</th>
                  </tr>
                </thead>
                <tbody>
                  <tr :for={row <- @data.maps} class="border-t border-white/5">
                    <td class="px-3 py-2 text-cyan-300">{row.map_id}</td>
                    <td class="px-3 py-2">{fmt(row.median_fps)}</td>
                    <td class="px-3 py-2">{ms(row.p95_load_ms)}</td>
                    <td class="px-3 py-2">{fmt(row.avg_jank)}</td>
                    <td class="px-3 py-2">{fmt(row.peak_memory_mb)}</td>
                  </tr>
                </tbody>
              </table>
            </div>
          </section>
        </div>

        <div class="mt-6 grid min-w-0 gap-4 xl:grid-cols-2">
          <.histogram id="perf-fps-histogram" title="FPS distribution" buckets={@data.fps_histogram} />
          <.histogram
            id="perf-load-histogram"
            title="Map load distribution"
            buckets={@data.load_histogram}
          />
        </div>

        <section id="perf-tiers" class="mt-6 rounded-2xl border border-white/10 bg-white/5 p-4">
          <h2 class="text-sm font-semibold">Device tier correlation</h2>
          <p class="mt-1 text-xs text-slate-500">
            Compare FPS, map load, and memory across low / mid / high devices.
          </p>
          <div class="mt-4 grid gap-3 md:grid-cols-3">
            <article
              :for={row <- @data.tiers}
              class="rounded-xl border border-white/10 bg-black/20 p-4"
            >
              <p class="text-xs uppercase tracking-[0.2em] text-slate-400">{row.device_tier}</p>
              <p class="mt-2 text-2xl font-semibold">{fmt(row.median_fps)} FPS</p>
              <p class="mt-2 text-xs text-slate-400">p95 map load {ms(row.p95_map_load_ms)}</p>
              <p class="text-xs text-slate-400">p1 FPS {fmt(row.avg_fps_p1)}</p>
              <p class="text-xs text-slate-400">peak {mb(row.peak_memory_mb)}</p>
              <p class="text-xs text-slate-500">{sample_hint(row.samples)}</p>
            </article>
          </div>
        </section>

        <div class="mt-6 grid gap-4 xl:grid-cols-3">
          <.breakdown_table id="perf-devices" title="By device model" rows={@data.devices} />
          <.breakdown_table id="perf-os" title="By OS version" rows={@data.os_versions} />
          <.breakdown_table id="perf-apps" title="By app version" rows={@data.app_versions} />
        </div>
      </div>
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :buckets, :list, required: true

  defp histogram(assigns) do
    max = assigns.buckets |> Enum.map(& &1.count) |> Enum.max(fn -> 1 end) |> max(1)
    assigns = assign(assigns, :max, max)

    ~H"""
    <section id={@id} class="min-w-0 rounded-2xl border border-white/10 bg-white/5 p-4">
      <h2 class="text-sm font-semibold">{@title}</h2>
      <div class="mt-4 flex h-40 items-end gap-2">
        <div :for={bucket <- @buckets} class="flex h-full flex-1 flex-col items-center justify-end">
          <div
            class="w-full rounded-t bg-cyan-400/80"
            style={"height: #{trunc(bucket.count / @max * 100)}%"}
            title={"#{bucket.label}: #{bucket.count}"}
          >
          </div>
          <p class="mt-2 text-[10px] text-slate-500">{bucket.label}</p>
        </div>
      </div>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :rows, :list, required: true

  defp breakdown_table(assigns) do
    ~H"""
    <section id={@id} class="min-w-0 rounded-2xl border border-white/10 bg-white/5 p-4">
      <h2 class="text-sm font-semibold">{@title}</h2>
      <ul class="mt-3 space-y-2 text-sm">
        <li :for={row <- @rows} class="flex items-center justify-between gap-3 text-slate-300">
          <span class="truncate">{row.key}</span>
          <span class="text-cyan-300">{fmt(row.median_fps)} FPS</span>
        </li>
      </ul>
      <p :if={@rows == []} class="mt-3 text-sm text-slate-500">No data yet.</p>
    </section>
    """
  end

  defp load(socket) do
    game = socket.assigns.current_game

    opts = [
      hours: socket.assigns.hours,
      app_version: socket.assigns.app_version,
      device_tier: socket.assigns.device_tier,
      map_id: socket.assigns.map_id
    ]

    data = Performance.dashboard(game.id, opts)

    map_options =
      Performance.dashboard(game.id, Keyword.put(opts, :map_id, nil)).maps
      |> Enum.map(& &1.map_id)

    socket
    |> assign(:data, data)
    |> assign(:map_options, map_options)
  end

  defp parse_hours(nil), do: 168

  defp parse_hours(value) do
    case Integer.parse(to_string(value)) do
      {hours, _} when hours in [24, 168, 720] -> hours
      _ -> 168
    end
  end

  defp fmt(nil), do: "—"
  defp fmt(value) when is_float(value), do: :erlang.float_to_binary(value, decimals: 1)
  defp fmt(value), do: to_string(value)

  defp ms(nil), do: "—"
  defp ms(value), do: "#{value} ms"

  defp mb(nil), do: "—"
  defp mb(value), do: "#{fmt(value)} MB"

  defp sample_hint(1), do: "1 sample"
  defp sample_hint(count), do: "#{count} samples"
end
