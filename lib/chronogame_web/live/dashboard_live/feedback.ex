defmodule ChronogameWeb.DashboardLive.Feedback do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Feedback

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Chronogame.PubSub, "feedback:#{socket.assigns.current_game.id}")
    end

    {:ok,
     socket
     |> assign(:selected, MapSet.new())
     |> assign(:filters, default_filters())}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, socket |> assign_filters(params) |> load()}
  end

  @impl true
  def handle_event("filter", params, socket) do
    {:noreply,
     push_patch(socket, to: feedback_path(socket, Map.merge(socket.assigns.filters, params)))}
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    selected = socket.assigns.selected

    selected =
      if MapSet.member?(selected, id),
        do: MapSet.delete(selected, id),
        else: MapSet.put(selected, id)

    {:noreply, assign(socket, :selected, selected)}
  end

  def handle_event("toggle_all", _params, socket) do
    ids = Enum.map(socket.assigns.entries, & &1.id)

    selected =
      if MapSet.size(socket.assigns.selected) == length(ids) do
        MapSet.new()
      else
        MapSet.new(ids)
      end

    {:noreply, assign(socket, :selected, selected)}
  end

  def handle_event("bulk", params, socket) do
    ids = MapSet.to_list(socket.assigns.selected)

    attrs =
      %{}
      |> maybe_param(params, "status")
      |> maybe_param(params, "tags")
      |> then(fn attrs ->
        if params["mark_read"] in ["true", "on"],
          do: Map.put(attrs, "mark_read", true),
          else: attrs
      end)

    {:ok, count} = Feedback.bulk_update(socket.assigns.current_game.id, ids, attrs)

    {:noreply,
     socket
     |> put_flash(:info, "Updated #{count} entries")
     |> assign(:selected, MapSet.new())
     |> load()}
  end

  @impl true
  def handle_info({:new_feedback, _entry}, socket), do: {:noreply, load(socket)}
  def handle_info({:feedback_updated, _entry}, socket), do: {:noreply, load(socket)}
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
      page_title={if @live_action == :insights, do: "Insights", else: "Feedback"}
    >
      <div class="mb-5 flex flex-wrap items-center gap-2">
        <.tab
          href={~p"/dashboard/games/#{@current_game.slug}/feedback?kind=feedback"}
          active={@live_action != :insights and @filters.kind == "feedback"}
          label="Feedback"
          count={@counts["feedback"].total}
        />
        <.tab
          href={~p"/dashboard/games/#{@current_game.slug}/feedback?kind=bug"}
          active={@live_action != :insights and @filters.kind == "bug"}
          label="Bugs"
          count={@counts["bug"].total}
        />
        <.tab
          href={~p"/dashboard/games/#{@current_game.slug}/feedback?kind=idea"}
          active={@live_action != :insights and @filters.kind == "idea"}
          label="Ideas"
          count={@counts["idea"].total}
        />
        <.tab
          href={~p"/dashboard/games/#{@current_game.slug}/feedback?kind=rating"}
          active={@live_action != :insights and @filters.kind == "rating"}
          label="Ratings"
          count={@counts["rating"].total}
        />
        <.tab
          href={~p"/dashboard/games/#{@current_game.slug}/feedback/insights"}
          active={@live_action == :insights}
          label="Insights"
        />
        <span
          id="inbox-unread-count"
          class="ml-auto rounded-full border border-cyan-400/30 bg-cyan-400/10 px-3 py-1 text-xs text-cyan-200"
        >
          {@unread} unread
        </span>
      </div>

      <%= if @live_action == :insights do %>
        <.insights_panel insights={@insights} />
      <% else %>
        <div class="mb-4 flex flex-wrap gap-2">
          <span
            :for={{status, count} <- @counts[@filters.kind].statuses}
            class={[
              "rounded-full border px-3 py-1 text-xs",
              @filters.status == status && "border-cyan-400/50 bg-cyan-400/10 text-cyan-200",
              @filters.status != status && "border-white/10 text-slate-400"
            ]}
          >
            {status_label(status)} · {count}
          </span>
        </div>

        <form
          id="feedback-filter"
          phx-change="filter"
          class="mb-4 grid gap-3 md:grid-cols-4 xl:grid-cols-7"
        >
          <input type="hidden" name="kind" value={@filters.kind} />
          <.filter_select name="status" label="Status" value={@filters.status}>
            <option value="">All statuses</option>
            <option
              :for={status <- Feedback.statuses_for(@filters.kind)}
              value={status}
              selected={@filters.status == status}
            >
              {status_label(status)}
            </option>
          </.filter_select>
          <.filter_select name="rating" label="Rating" value={@filters.rating}>
            <option value="">All ratings</option>
            <option :for={n <- 1..5} value={n} selected={@filters.rating == to_string(n)}>{n}</option>
          </.filter_select>
          <.filter_select name="map_id" label="Map" value={@filters.map_id}>
            <option value="">All maps</option>
            <option :for={map_id <- @map_ids} value={map_id} selected={@filters.map_id == map_id}>
              {map_id}
            </option>
          </.filter_select>
          <.filter_select name="app_version" label="App version" value={@filters.app_version}>
            <option value="">All versions</option>
            <option
              :for={version <- @app_versions}
              value={version}
              selected={@filters.app_version == version}
            >
              {version}
            </option>
          </.filter_select>
          <.filter_select name="platform" label="Platform" value={@filters.platform}>
            <option value="">All platforms</option>
            <option
              :for={platform <- @platforms}
              value={platform}
              selected={@filters.platform == platform}
            >
              {platform}
            </option>
          </.filter_select>
          <.filter_select name="screenshot" label="Screenshot" value={@filters.screenshot}>
            <option value="">Any</option>
            <option value="yes" selected={@filters.screenshot == "yes"}>Has screenshot</option>
            <option value="no" selected={@filters.screenshot == "no"}>No screenshot</option>
          </.filter_select>
          <label class="text-xs text-slate-400">
            Search
            <input
              type="search"
              name="q"
              value={@filters.q}
              placeholder="Search inbox"
              class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
            />
          </label>
        </form>

        <form
          :if={MapSet.size(@selected) > 0}
          id="feedback-bulk"
          phx-submit="bulk"
          class="mb-4 flex flex-wrap items-end gap-3 rounded-2xl border border-cyan-400/20 bg-cyan-400/5 p-3"
        >
          <p class="text-sm text-cyan-200">{MapSet.size(@selected)} selected</p>
          <label class="text-xs text-slate-400">
            Status
            <select
              name="status"
              class="mt-1 rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
            >
              <option value="">Keep status</option>
              <option :for={status <- Feedback.statuses_for(@filters.kind)} value={status}>
                {status_label(status)}
              </option>
            </select>
          </label>
          <label class="text-xs text-slate-400">
            Add tags
            <input
              type="text"
              name="tags"
              placeholder="ui, harbor"
              class="mt-1 rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
            />
          </label>
          <label class="flex items-center gap-2 text-sm text-slate-300">
            <input type="checkbox" name="mark_read" value="true" class="rounded border-white/20" />
            Mark read
          </label>
          <button
            type="submit"
            class="rounded-xl bg-cyan-400 px-3 py-2 text-sm font-semibold text-slate-950 transition hover:bg-cyan-300"
          >
            Apply
          </button>
        </form>

        <div class="overflow-hidden rounded-2xl border border-white/10">
          <table class="min-w-full text-sm">
            <thead class="bg-white/5 text-left text-slate-400">
              <tr>
                <th class="px-3 py-3">
                  <input
                    id="feedback-select-all"
                    type="checkbox"
                    phx-click="toggle_all"
                    checked={@entries != [] and MapSet.size(@selected) == length(@entries)}
                  />
                </th>
                <th class="px-3 py-3">When</th>
                <th class="px-3 py-3">Entry</th>
                <th class="px-3 py-3">Status</th>
                <th class="px-3 py-3">Rating</th>
                <th class="px-3 py-3">Context</th>
              </tr>
            </thead>
            <tbody id="feedback-entries">
              <tr :if={@entries == []} class="border-t border-white/5">
                <td colspan="6" class="px-4 py-8 text-center text-slate-500">
                  No matching feedback.
                </td>
              </tr>
              <tr
                :for={entry <- @entries}
                id={"feedback-#{entry.id}"}
                class={[
                  "border-t border-white/5 hover:bg-white/5",
                  is_nil(entry.read_at) && "bg-cyan-400/5"
                ]}
              >
                <td class="px-3 py-3">
                  <input
                    type="checkbox"
                    phx-click="toggle"
                    phx-value-id={entry.id}
                    checked={MapSet.member?(@selected, entry.id)}
                  />
                </td>
                <td class="px-3 py-3 text-slate-400">{format_dt(entry.inserted_at)}</td>
                <td class="px-3 py-3">
                  <.link
                    navigate={~p"/dashboard/games/#{@current_game.slug}/feedback/#{entry.id}"}
                    class="font-medium text-cyan-300 hover:underline"
                  >
                    {entry.body || rating_only_label(entry)}
                  </.link>
                  <p class="mt-1 text-xs text-slate-500">
                    {entry.install_id || "anonymous"}
                    <span :if={entry.kind == "idea"}> · +{entry.plus_one_count || 0}</span>
                    <span :if={entry.severity}> · {entry.severity}</span>
                    <span :if={entry.screenshot_key}> · screenshot</span>
                  </p>
                  <p :if={entry.tags != []} class="mt-1 flex flex-wrap gap-1">
                    <span
                      :for={tag <- entry.tags}
                      class="rounded-full bg-white/10 px-2 py-0.5 text-[11px] text-slate-300"
                    >
                      {tag}
                    </span>
                  </p>
                </td>
                <td class="px-3 py-3">{status_label(entry.status)}</td>
                <td class="px-3 py-3">{entry.rating || "—"}</td>
                <td class="px-3 py-3 text-xs text-slate-400">
                  {entry.platform || "—"} · {entry.app_version || "unknown"}
                  <span :if={entry.map_id}> · {entry.map_id}</span>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      <% end %>
    </Layouts.app>
    """
  end

  attr :href, :string, required: true
  attr :label, :string, required: true
  attr :active, :boolean, default: false
  attr :count, :integer, default: nil

  defp tab(assigns) do
    ~H"""
    <.link
      patch={@href}
      class={[
        "rounded-xl px-3 py-2 text-sm transition",
        @active && "bg-cyan-400 font-semibold text-slate-950",
        !@active && "border border-white/10 text-slate-300 hover:bg-white/5"
      ]}
    >
      {@label}
      <span :if={@count} class="ml-1 text-xs opacity-80">{@count}</span>
    </.link>
    """
  end

  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :value, :string, default: ""
  slot :inner_block, required: true

  defp filter_select(assigns) do
    ~H"""
    <label class="text-xs text-slate-400">
      {@label}
      <select
        name={@name}
        class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
      >
        {render_slot(@inner_block)}
      </select>
    </label>
    """
  end

  attr :insights, :map, required: true

  defp insights_panel(assigns) do
    ~H"""
    <div id="feedback-insights" class="space-y-4">
      <div class="grid gap-4 md:grid-cols-3">
        <.stat_card
          label="Average rating"
          value={format_avg(@insights.average)}
          hint="Last 30 days"
        />
        <.stat_card
          label="Rated entries"
          value={Enum.reduce(@insights.over_time, 0, &(&1.count + &2))}
          hint="With a 1–5 score"
        />
        <.stat_card
          label="Maps rated"
          value={length(@insights.by_map)}
          hint="Distinct map_id values"
        />
      </div>

      <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">Average rating over time</h2>
        <div class="mt-4 flex h-40 items-end gap-2">
          <div
            :for={point <- @insights.over_time}
            class="flex h-full min-w-8 flex-1 flex-col items-center justify-end"
          >
            <p class="mb-1 text-[11px] text-cyan-200">{format_avg(point.average)}</p>
            <div
              class="w-full rounded-t bg-cyan-400/80"
              style={"height: #{rating_height(point.average)}%"}
              title={"#{format_avg(point.average)} · #{point.count}"}
            >
            </div>
            <p class="mt-1 text-[10px] text-slate-500">{bucket_label(point.bucket)}</p>
          </div>
        </div>
        <p :if={@insights.over_time == []} class="mt-3 text-sm text-slate-500">No ratings yet.</p>
      </section>

      <div class="grid gap-4 lg:grid-cols-2">
        <.rating_table title="Ratings per map" rows={@insights.by_map} />
        <.rating_table title="Ratings per app version" rows={@insights.by_app_version} />
      </div>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :rows, :list, required: true

  defp rating_table(assigns) do
    ~H"""
    <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
      <h2 class="text-sm font-semibold">{@title}</h2>
      <table class="mt-3 min-w-full text-sm">
        <thead class="text-left text-slate-500">
          <tr>
            <th class="py-2">Name</th>
            <th class="py-2">Average</th>
            <th class="py-2">Count</th>
          </tr>
        </thead>
        <tbody>
          <tr :for={row <- @rows} class="border-t border-white/5">
            <td class="py-2">{row.key}</td>
            <td class="py-2 text-cyan-300">{format_avg(row.average)}</td>
            <td class="py-2 text-slate-400">{row.count}</td>
          </tr>
          <tr :if={@rows == []}>
            <td colspan="3" class="py-4 text-slate-500">No ratings yet.</td>
          </tr>
        </tbody>
      </table>
    </section>
    """
  end

  defp load(socket) do
    game_id = socket.assigns.current_game.id
    filters = socket.assigns.filters

    entries =
      if socket.assigns.live_action == :insights do
        []
      else
        Feedback.list(game_id,
          kind: filters.kind,
          status: filters.status,
          rating: filters.rating,
          map_id: filters.map_id,
          app_version: filters.app_version,
          platform: filters.platform,
          has_screenshot: screenshot_flag(filters.screenshot),
          q: filters.q,
          limit: 100
        )
      end

    assign(socket,
      entries: entries,
      counts: Feedback.counts_by_kind_status(game_id),
      unread: Feedback.unread_count(game_id),
      map_ids: Feedback.list_map_ids(game_id),
      app_versions: Feedback.list_app_versions(game_id),
      platforms: Feedback.list_platforms(game_id),
      insights: Feedback.insights(game_id)
    )
  end

  defp assign_filters(socket, params) do
    kind =
      cond do
        socket.assigns.live_action == :insights -> socket.assigns.filters[:kind] || "feedback"
        params["kind"] in Feedback.kinds() -> params["kind"]
        true -> "feedback"
      end

    assign(socket, :filters, %{
      kind: kind,
      status: params["status"] || "",
      rating: params["rating"] || "",
      map_id: params["map_id"] || "",
      app_version: params["app_version"] || "",
      platform: params["platform"] || "",
      screenshot: params["screenshot"] || "",
      q: params["q"] || ""
    })
  end

  defp default_filters do
    %{
      kind: "feedback",
      status: "",
      rating: "",
      map_id: "",
      app_version: "",
      platform: "",
      screenshot: "",
      q: ""
    }
  end

  defp feedback_path(socket, params) do
    query =
      params
      |> stringify_filters()
      |> Enum.reject(fn {_k, v} -> v in [nil, ""] end)
      |> Map.new()

    ~p"/dashboard/games/#{socket.assigns.current_game.slug}/feedback?#{query}"
  end

  defp stringify_filters(params) do
    %{
      "kind" => params[:kind] || params["kind"],
      "status" => params[:status] || params["status"],
      "rating" => params[:rating] || params["rating"],
      "map_id" => params[:map_id] || params["map_id"],
      "app_version" => params[:app_version] || params["app_version"],
      "platform" => params[:platform] || params["platform"],
      "screenshot" => params[:screenshot] || params["screenshot"],
      "q" => params[:q] || params["q"]
    }
  end

  defp screenshot_flag("yes"), do: true
  defp screenshot_flag("no"), do: false
  defp screenshot_flag(_), do: nil

  defp maybe_param(attrs, params, key) do
    case params[key] do
      value when value in [nil, ""] -> attrs
      value -> Map.put(attrs, key, value)
    end
  end

  defp status_label(status) do
    status
    |> to_string()
    |> String.replace("_", " ")
    |> String.capitalize()
  end

  defp rating_only_label(%{rating: rating}) when is_integer(rating), do: "Rating #{rating}"
  defp rating_only_label(_), do: "No comment"

  defp format_avg(nil), do: "—"
  defp format_avg(value) when is_float(value), do: :erlang.float_to_binary(value, decimals: 2)
  defp format_avg(value), do: to_string(value)

  defp rating_height(nil), do: 0
  defp rating_height(avg) when is_number(avg), do: trunc(avg / 5 * 100)

  defp bucket_label(%DateTime{} = dt), do: Calendar.strftime(dt, "%b %d")
  defp bucket_label(%NaiveDateTime{} = dt), do: Calendar.strftime(dt, "%b %d")
  defp bucket_label(other), do: to_string(other)
end
