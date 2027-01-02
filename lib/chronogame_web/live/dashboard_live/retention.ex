defmodule ChronogameWeb.DashboardLive.Retention do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Analytics.Retention

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, load(socket, params)}
  end

  @impl true
  def handle_event("filter", params, socket) do
    query =
      params
      |> Map.take([
        "from",
        "to",
        "grain",
        "mode",
        "platform",
        "app_version",
        "country",
        "variant"
      ])
      |> Enum.reject(fn {_k, v} -> v in [nil, ""] end)
      |> Map.new()

    {:noreply,
     push_patch(socket,
       to: ~p"/dashboard/games/#{socket.assigns.current_game.slug}/retention?#{query}"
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
      page_title="Retention"
    >
      <div id="retention-page" class="space-y-6">
        <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <div class="flex flex-wrap items-start justify-between gap-3">
            <div>
              <h2 class="text-sm font-semibold text-slate-100">Cohort retention</h2>
              <p class="mt-1 max-w-3xl text-sm text-slate-400">
                Install day is the first <span class="text-slate-200">first_open</span>
                or <span class="text-slate-200">session_start</span>
                when either event exists; otherwise the first stored event.
                Opted-out and deleted players are excluded.
              </p>
            </div>
            <p class="text-xs uppercase tracking-[0.2em] text-cyan-300">
              {@report.total_players} players in range
            </p>
          </div>

          <form
            id="retention-filters"
            phx-change="filter"
            class="mt-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-4"
          >
            <.filter_field label="From">
              <input
                id="retention-from"
                type="date"
                name="from"
                value={Date.to_iso8601(@filters.from)}
                class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
              />
            </.filter_field>
            <.filter_field label="To">
              <input
                id="retention-to"
                type="date"
                name="to"
                value={Date.to_iso8601(@filters.to)}
                class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
              />
            </.filter_field>
            <.filter_field label="Cohort">
              <select
                id="retention-grain"
                name="grain"
                class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
              >
                <option value="day" selected={@filters.grain == "day"}>Install day</option>
                <option value="week" selected={@filters.grain == "week"}>Install week</option>
              </select>
            </.filter_field>
            <.filter_field label="Metric">
              <select
                id="retention-mode"
                name="mode"
                class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
              >
                <option value="classic" selected={@filters.mode == "classic"}>Classic N-day</option>
                <option value="rolling" selected={@filters.mode == "rolling"}>Rolling</option>
              </select>
            </.filter_field>
            <.filter_field label="Platform">
              <select
                id="retention-platform"
                name="platform"
                class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
              >
                <option value="">All platforms</option>
                <option
                  :for={value <- @options.platforms}
                  value={value}
                  selected={@filters.platform == value}
                >
                  {value}
                </option>
              </select>
            </.filter_field>
            <.filter_field label="App version">
              <select
                id="retention-app-version"
                name="app_version"
                class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
              >
                <option value="">All versions</option>
                <option
                  :for={value <- @options.app_versions}
                  value={value}
                  selected={@filters.app_version == value}
                >
                  {value}
                </option>
              </select>
            </.filter_field>
            <.filter_field :if={@report.country_available?} label="Country">
              <select
                id="retention-country"
                name="country"
                class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
              >
                <option value="">All countries</option>
                <option
                  :for={value <- @options.countries}
                  value={value}
                  selected={@filters.country == value}
                >
                  {value}
                </option>
              </select>
            </.filter_field>
            <.filter_field :if={@options.experiment} label="Experiment">
              <select
                id="retention-variant"
                name="variant"
                class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
              >
                <option value="">All variants</option>
                <option
                  :for={value <- @options.variants}
                  value={value}
                  selected={@filters.variant == value}
                >
                  {value}
                </option>
              </select>
            </.filter_field>
          </form>
        </section>

        <div id="retention-summary" class="grid gap-4 md:grid-cols-2 xl:grid-cols-5">
          <.stat_card
            :for={offset <- [1, 3, 7, 14, 30]}
            label={"D#{offset}"}
            value={format_rate(@report.summary[offset].rate)}
            hint={"#{@report.summary[offset].retained} / #{@report.summary[offset].cohort} mature players"}
          />
        </div>

        <section id="retention-curve" class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <div class="mb-4 flex items-center justify-between">
            <h2 class="text-sm font-semibold text-slate-200">Retention curve</h2>
            <p class="text-xs text-slate-500">
              {if @filters.mode == "rolling", do: "Rolling", else: "Classic"} · mature cohorts only
            </p>
          </div>
          <%= if Enum.any?(@report.curve, & &1.rate) do %>
            <svg viewBox="0 0 680 220" class="h-56 w-full" role="img" aria-label="Retention curve">
              <line x1="52" y1="24" x2="52" y2="196" stroke="rgba(148,163,184,0.35)" />
              <line x1="52" y1="196" x2="656" y2="196" stroke="rgba(148,163,184,0.35)" />
              <text x="6" y="28" fill="#94a3b8" font-size="11">100%</text>
              <text x="12" y="114" fill="#94a3b8" font-size="11">50%</text>
              <text x="18" y="200" fill="#94a3b8" font-size="11">0%</text>
              <polyline
                fill="none"
                stroke="rgba(34,211,238,0.95)"
                stroke-width="3"
                points={curve_points(@report.curve)}
              />
              <g :for={point <- curve_dots(@report.curve)}>
                <circle cx={point.x} cy={point.y} r="3.5" fill="#67e8f9" />
              </g>
            </svg>
            <div class="mt-2 flex justify-between text-[11px] text-slate-500">
              <span>D0</span>
              <span>D7</span>
              <span>D14</span>
              <span>D30</span>
            </div>
          <% else %>
            <p class="text-sm text-slate-500">No mature retention points in this range yet.</p>
          <% end %>
        </section>

        <section id="retention-triangle" class="overflow-hidden rounded-2xl border border-white/10">
          <div class="flex items-center justify-between border-b border-white/10 bg-white/5 px-4 py-3">
            <h2 class="text-sm font-semibold">Cohort triangle</h2>
            <p class="text-xs text-slate-500">Empty cells are not mature yet</p>
          </div>
          <div class="overflow-x-auto">
            <table class="min-w-full text-sm">
              <thead class="bg-white/5 text-left text-slate-400">
                <tr>
                  <th class="px-4 py-3">Cohort</th>
                  <th class="px-4 py-3">Size</th>
                  <th :for={offset <- @report.offsets} class="px-3 py-3">D{offset}</th>
                </tr>
              </thead>
              <tbody>
                <tr
                  :for={cohort <- @report.cohorts}
                  id={"cohort-#{Date.to_iso8601(cohort.key)}"}
                  class="border-t border-white/5"
                >
                  <td class="px-4 py-2 text-slate-200">{cohort.label}</td>
                  <td class="px-4 py-2 text-cyan-300">{cohort.size}</td>
                  <td
                    :for={cell <- cohort.cells}
                    class="px-3 py-2 text-center tabular-nums"
                    style={cell_style(cell)}
                    title={cell_title(cell)}
                  >
                    {format_cell(cell)}
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
          <p :if={@report.cohorts == []} class="px-4 py-6 text-sm text-slate-500">
            No installs in this range.
          </p>
        </section>
      </div>
    </Layouts.app>
    """
  end

  attr :label, :string, required: true
  slot :inner_block, required: true

  defp filter_field(assigns) do
    ~H"""
    <label class="text-xs text-slate-400">
      {@label}
      {render_slot(@inner_block)}
    </label>
    """
  end

  defp load(socket, params) do
    game = socket.assigns.current_game

    if is_nil(game) do
      socket
      |> put_flash(:error, "Pick a game to view retention.")
      |> push_navigate(to: ~p"/dashboard")
    else
      filters = parse_filters(params)
      options = Retention.filter_options(game.id)

      report =
        Retention.report(game.id,
          from: filters.from,
          to: filters.to,
          grain: filters.grain,
          mode: filters.mode,
          platform: filters.platform,
          app_version: filters.app_version,
          country: filters.country,
          variant: filters.variant
        )

      assign(socket,
        filters: filters,
        options: options,
        report: report
      )
    end
  end

  defp parse_filters(params) do
    today = Date.utc_today()
    to = parse_date(params["to"], today)
    from = parse_date(params["from"], Date.add(to, -44))

    %{
      from: from,
      to: to,
      grain: if(params["grain"] == "week", do: "week", else: "day"),
      mode: if(params["mode"] == "rolling", do: "rolling", else: "classic"),
      platform: blank_to_nil(params["platform"]),
      app_version: blank_to_nil(params["app_version"]),
      country: blank_to_nil(params["country"]),
      variant: blank_to_nil(params["variant"])
    }
  end

  defp parse_date(nil, default), do: default
  defp parse_date("", default), do: default

  defp parse_date(value, default) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      _ -> default
    end
  end

  defp format_rate(nil), do: "—"
  defp format_rate(rate), do: "#{rate}%"

  defp format_cell(%{available?: false}), do: "—"
  defp format_cell(%{rate: rate}), do: "#{rate}%"

  defp cell_title(%{available?: false}), do: "Not mature yet"
  defp cell_title(cell), do: "#{cell.retained} retained"

  defp cell_style(%{available?: false}), do: "background-color: transparent; color: #64748b;"

  defp cell_style(%{rate: rate}) do
    alpha = 0.08 + rate / 100 * 0.72
    "background-color: rgba(34, 211, 238, #{Float.round(alpha, 3)}); color: #ecfeff;"
  end

  defp curve_points(curve) do
    curve
    |> curve_dots()
    |> Enum.map_join(" ", fn point -> "#{point.x},#{point.y}" end)
  end

  defp curve_dots(curve) do
    curve
    |> Enum.filter(&is_number(&1.rate))
    |> Enum.map(fn point ->
      x = 52 + point.offset / 30 * 604
      y = 196 - point.rate / 100 * 172
      %{x: Float.round(x, 1), y: Float.round(y, 1)}
    end)
  end

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value
end
