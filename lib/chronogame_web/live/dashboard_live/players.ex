defmodule ChronogameWeb.DashboardLive.Players do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Players.Insights

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, "Overview")}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    range = Insights.normalize_range(params["range"] || "7d")
    filters = Insights.normalize_filters(params)

    {:noreply,
     socket
     |> assign(:range, range)
     |> assign(:filters, filters)
     |> load_snapshot()}
  end

  @impl true
  def handle_event("set_range", %{"range" => range}, socket) do
    {:noreply, push_patch(socket, to: players_path(socket, range, socket.assigns.filters))}
  end

  def handle_event("toggle_filter", %{"key" => key, "val" => value}, socket) do
    filters = socket.assigns.filters

    filters =
      cond do
        value in [nil, "", "(unknown)"] ->
          filters

        Map.get(filters, key) == value ->
          Map.delete(filters, key)

        true ->
          Map.put(filters, key, value)
      end

    {:noreply, push_patch(socket, to: players_path(socket, socket.assigns.range, filters))}
  end

  def handle_event("clear_filters", _params, socket) do
    {:noreply, push_patch(socket, to: players_path(socket, socket.assigns.range, %{}))}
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
      page_title="Overview"
    >
      <div class="flex flex-wrap items-end justify-between gap-4">
        <div>
          <p class="text-sm text-slate-400">
            Unique players, latest device and version per install. Counts exclude opted-out and deleted players.
          </p>
        </div>
        <div class="flex flex-wrap items-center gap-3">
          <form id="players-range" phx-change="set_range">
            <label class="text-xs uppercase tracking-[0.2em] text-slate-500">
              Range
              <select
                name="range"
                class="mt-1 rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
              >
                <option :for={range <- Insights.ranges()} value={range} selected={@range == range}>
                  {range_label(range)}
                </option>
              </select>
            </label>
          </form>
          <.link
            navigate={~p"/dashboard/games/#{@current_game.slug}/players/directory"}
            class="rounded-xl border border-white/10 px-3 py-2 text-sm text-slate-200 hover:bg-white/5"
          >
            Directory
          </.link>
        </div>
      </div>

      <div
        :if={@filters != %{}}
        id="players-active-filters"
        class="mt-4 flex flex-wrap items-center gap-2"
      >
        <span class="text-xs uppercase tracking-[0.2em] text-slate-500">Filters</span>
        <button
          :for={{key, value} <- @filters}
          id={"filter-#{key}"}
          type="button"
          phx-click="toggle_filter"
          phx-value-key={key}
          phx-value-val={value}
          class="rounded-full border border-cyan-400/40 bg-cyan-400/10 px-3 py-1 text-xs text-cyan-200 hover:bg-cyan-400/20"
        >
          {filter_label(key)}: {value} ×
        </button>
        <button
          id="clear-player-filters"
          type="button"
          phx-click="clear_filters"
          class="text-xs text-slate-400 hover:text-white"
        >
          Clear
        </button>
      </div>

      <div class="mt-6 grid gap-4 md:grid-cols-2 xl:grid-cols-4">
        <.stat_card
          label="All-time players"
          value={@snapshot.all_time}
          hint="Unique installs ever seen"
        />
        <.stat_card
          label="Players in range"
          value={@snapshot.range_total}
          hint={range_label(@range)}
        />
        <.stat_card
          label="New"
          value={if(@range == "all", do: "—", else: @snapshot.new_players)}
          hint="First seen in this range"
        />
        <.stat_card
          label="Returning"
          value={if(@range == "all", do: "—", else: @snapshot.returning_players)}
          hint="Seen before this range"
        />
      </div>

      <section class="mt-6 rounded-2xl border border-white/10 bg-white/5 p-4">
        <div class="mb-4 flex items-center justify-between gap-3">
          <div>
            <h2 class="text-sm font-semibold text-slate-200">App version adoption</h2>
            <p class="text-xs text-slate-500">Unique players per app version over time</p>
          </div>
        </div>
        <.version_trend trend={@snapshot.version_trend} />
      </section>

      <div class="mt-6 grid gap-4 xl:grid-cols-2">
        <.breakdown_card
          id="breakdown-device"
          title="Device model or type"
          rows={@snapshot.breakdowns.device}
          filters={@filters}
        />
        <.breakdown_card
          id="breakdown-tier"
          title="Device tier"
          rows={@snapshot.breakdowns.device_tier}
          filters={@filters}
        />
        <.breakdown_card
          id="breakdown-platform"
          title="Platform"
          rows={@snapshot.breakdowns.platform}
          filters={@filters}
        />
        <.breakdown_card
          id="breakdown-os"
          title="OS version"
          rows={@snapshot.breakdowns.os}
          filters={@filters}
        />
        <.breakdown_card
          id="breakdown-app-version"
          title="App version"
          rows={@snapshot.breakdowns.app_version}
          filters={@filters}
        />
        <.breakdown_card
          id="breakdown-content-version"
          title="Content version"
          rows={@snapshot.breakdowns.content_version}
          filters={@filters}
        />
      </div>
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :rows, :list, required: true
  attr :filters, :map, required: true

  defp breakdown_card(assigns) do
    max_count =
      assigns.rows
      |> Enum.map(& &1.count)
      |> Enum.max(fn -> 1 end)
      |> max(1)

    assigns = assign(assigns, :max_count, max_count)

    ~H"""
    <section id={@id} class="rounded-2xl border border-white/10 bg-white/5 p-4">
      <h2 class="text-sm font-semibold text-slate-200">{@title}</h2>
      <p :if={@rows == []} class="mt-3 text-sm text-slate-500">No players in this range.</p>
      <ul class="mt-3 space-y-2">
        <li :for={row <- @rows}>
          <button
            type="button"
            id={"#{@id}-#{slug(row.value)}"}
            phx-click="toggle_filter"
            phx-value-key={row.filter_key}
            phx-value-val={row.value}
            disabled={row.value == "(unknown)"}
            class={[
              "group w-full rounded-xl px-2 py-1.5 text-left transition",
              selected?(@filters, row) && "bg-cyan-400/10 ring-1 ring-cyan-400/40",
              row.value != "(unknown)" && "hover:bg-white/5",
              row.value == "(unknown)" && "cursor-default opacity-70"
            ]}
          >
            <div class="flex items-center justify-between gap-3 text-sm">
              <span class="truncate text-slate-200">{row.value}</span>
              <span class="tabular-nums text-cyan-300">{row.count}</span>
            </div>
            <div class="mt-1 h-1.5 overflow-hidden rounded-full bg-white/10">
              <div
                class="h-full rounded-full bg-cyan-400/80 transition-all group-hover:bg-cyan-300"
                style={"width: #{trunc(row.count / @max_count * 100)}%"}
              >
              </div>
            </div>
          </button>
        </li>
      </ul>
    </section>
    """
  end

  attr :trend, :map, required: true

  defp version_trend(assigns) do
    colors = [
      "bg-cyan-400",
      "bg-violet-400",
      "bg-amber-300",
      "bg-emerald-400",
      "bg-rose-400",
      "bg-sky-300"
    ]

    version_colors =
      assigns.trend.versions
      |> Enum.with_index()
      |> Map.new(fn {version, idx} -> {version, Enum.at(colors, rem(idx, length(colors)))} end)

    max_total =
      assigns.trend.buckets
      |> Enum.map(fn bucket -> bucket_total(assigns.trend.points, bucket) end)
      |> Enum.max(fn -> 1 end)
      |> max(1)

    assigns =
      assigns
      |> assign(:version_colors, version_colors)
      |> assign(:max_total, max_total)

    ~H"""
    <div id="players-version-trend">
      <p :if={@trend.points == []} class="text-sm text-slate-500">
        No player activity in this range.
      </p>
      <div :if={@trend.points != []} class="flex h-48 items-end gap-1">
        <div
          :for={bucket <- @trend.buckets}
          class="flex h-full flex-1 flex-col justify-end"
          title={bucket_title(@trend.points, bucket)}
        >
          <p class="mb-1 text-center text-[10px] tabular-nums text-slate-500">
            {bucket_total(@trend.points, bucket)}
          </p>
          <div class="flex min-h-0 flex-1 flex-col-reverse overflow-hidden rounded-t">
            <div
              :for={version <- @trend.versions}
              class={["w-full", Map.get(@version_colors, version, "bg-cyan-400")]}
              style={"height: #{segment_height(@trend.points, bucket, version, @max_total)}%"}
            >
            </div>
          </div>
          <p class="mt-1 truncate text-center text-[10px] text-slate-500">{short_bucket(bucket)}</p>
        </div>
      </div>
      <div :if={@trend.versions != []} class="mt-3 flex flex-wrap gap-3 text-xs text-slate-400">
        <span :for={version <- @trend.versions} class="inline-flex items-center gap-1.5">
          <span class={["h-2 w-2 rounded-full", Map.get(@version_colors, version, "bg-cyan-400")]}></span>
          {version}
        </span>
      </div>
    </div>
    """
  end

  defp load_snapshot(socket) do
    snapshot =
      Insights.snapshot(socket.assigns.current_game.id,
        range: socket.assigns.range,
        filters: socket.assigns.filters
      )

    assign(socket, :snapshot, snapshot)
  end

  defp players_path(socket, range, filters) do
    query =
      filters
      |> Map.put("range", range)
      |> URI.encode_query()

    "/dashboard/games/#{socket.assigns.current_game.slug}/players?#{query}"
  end

  defp selected?(filters, row), do: Map.get(filters, row.filter_key) == row.value

  defp range_label("24h"), do: "Last 24 hours"
  defp range_label("7d"), do: "Last 7 days"
  defp range_label("14d"), do: "Last 14 days"
  defp range_label("30d"), do: "Last 30 days"
  defp range_label("90d"), do: "Last 90 days"
  defp range_label("all"), do: "All time"
  defp range_label(_), do: "Last 7 days"

  defp filter_label("device_model"), do: "Device"
  defp filter_label("device_tier"), do: "Tier"
  defp filter_label("platform"), do: "Platform"
  defp filter_label("os"), do: "OS"
  defp filter_label("app_version"), do: "App"
  defp filter_label("content_version"), do: "Content"
  defp filter_label(key), do: key

  defp slug(value) do
    value
    |> to_string()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.trim("-")
  end

  defp bucket_total(points, bucket) do
    points
    |> Enum.filter(&(&1.bucket == bucket))
    |> Enum.map(& &1.count)
    |> Enum.sum()
  end

  defp segment_height(points, bucket, version, max_total) do
    count =
      points
      |> Enum.find(%{count: 0}, &(&1.bucket == bucket and &1.app_version == version))
      |> Map.get(:count)

    trunc(count / max_total * 100)
  end

  defp bucket_title(points, bucket) do
    parts =
      points
      |> Enum.filter(&(&1.bucket == bucket))
      |> Enum.map(&"#{&1.app_version}: #{&1.count}")
      |> Enum.join(" · ")

    "#{format_bucket(bucket)} · #{parts}"
  end

  defp format_bucket(%DateTime{} = dt), do: Calendar.strftime(dt, "%Y-%m-%d %H:%M")
  defp format_bucket(%NaiveDateTime{} = dt), do: Calendar.strftime(dt, "%Y-%m-%d %H:%M")
  defp format_bucket(other), do: to_string(other)

  defp short_bucket(%DateTime{} = dt), do: Calendar.strftime(dt, "%m-%d")
  defp short_bucket(%NaiveDateTime{} = dt), do: Calendar.strftime(dt, "%m-%d")
  defp short_bucket(other), do: to_string(other)
end
