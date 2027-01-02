defmodule ChronogameWeb.DashboardLive.Issues do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Crashes

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Chronogame.PubSub, "issues:#{socket.assigns.current_game.id}")
    end

    {:ok, socket |> assign(:status, "unresolved") |> load_issues()}
  end

  @impl true
  def handle_event("filter", %{"status" => status}, socket) do
    {:noreply, socket |> assign(:status, status) |> load_issues()}
  end

  @impl true
  def handle_info({:issue_updated, _issue, _change}, socket) do
    {:noreply, load_issues(socket)}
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
      page_title="Issues/Crashes"
    >
      <form phx-change="filter" class="mb-4">
        <select name="status" class="rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm">
          <option value="unresolved" selected={@status == "unresolved"}>Unresolved</option>
          <option value="resolved" selected={@status == "resolved"}>Resolved</option>
          <option value="ignored" selected={@status == "ignored"}>Ignored</option>
          <option value="all" selected={@status == "all"}>All</option>
        </select>
      </form>

      <div class="overflow-hidden rounded-2xl border border-white/10">
        <table class="min-w-full text-sm">
          <thead class="bg-white/5 text-left text-slate-400">
            <tr>
              <th class="px-4 py-3">Issue</th>
              <th class="px-4 py-3">Count</th>
              <th class="px-4 py-3">Users</th>
              <th class="px-4 py-3">First seen</th>
              <th class="px-4 py-3">Last seen</th>
              <th class="px-4 py-3">Release</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={issue <- @issues} class="border-t border-white/5 hover:bg-white/5">
              <td class="px-4 py-2">
                <.link
                  navigate={~p"/dashboard/games/#{@current_game.slug}/issues/#{issue.id}"}
                  class="text-cyan-300 hover:underline"
                >
                  {issue.title}
                </.link>
              </td>
              <td class="px-4 py-2">{issue.event_count}</td>
              <td class="px-4 py-2">{issue.user_count}</td>
              <td class="px-4 py-2 text-slate-400">{format_dt(issue.first_seen_at)}</td>
              <td class="px-4 py-2 text-slate-400">{format_dt(issue.last_seen_at)}</td>
              <td class="px-4 py-2">{issue.last_release}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </Layouts.app>
    """
  end

  defp load_issues(socket) do
    issues = Crashes.list_issues(socket.assigns.current_game.id, status: socket.assigns.status)
    assign(socket, :issues, issues)
  end
end
