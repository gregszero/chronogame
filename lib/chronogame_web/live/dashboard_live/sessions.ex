defmodule ChronogameWeb.DashboardLive.Sessions do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Sessions

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:filter_player, "")
     |> assign(:filter_platform, "")
     |> assign(:filter_from, "")
     |> assign(:filter_to, "")
     |> load()}
  end

  @impl true
  def handle_event("filter", params, socket) do
    {:noreply,
     socket
     |> assign(:filter_player, params["player"] || "")
     |> assign(:filter_platform, params["platform"] || "")
     |> assign(:filter_from, params["from"] || "")
     |> assign(:filter_to, params["to"] || "")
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
      page_title="Sessions"
    >
      <form id="sessions-filter" phx-change="filter" class="mb-4 grid gap-3 md:grid-cols-4">
        <input
          type="text"
          name="player"
          value={@filter_player}
          placeholder="Filter by player"
          class="rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
        />
        <input
          type="text"
          name="platform"
          value={@filter_platform}
          placeholder="Platform"
          class="rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
        />
        <input
          type="date"
          name="from"
          value={@filter_from}
          class="rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
        />
        <input
          type="date"
          name="to"
          value={@filter_to}
          class="rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
        />
      </form>

      <div class="overflow-hidden rounded-2xl border border-white/10">
        <table class="min-w-full text-sm">
          <thead class="bg-white/5 text-left text-slate-400">
            <tr>
              <th class="px-4 py-3">Session</th>
              <th class="px-4 py-3">Player</th>
              <th class="px-4 py-3">Platform</th>
              <th class="px-4 py-3">App</th>
              <th class="px-4 py-3">Start</th>
              <th class="px-4 py-3">Duration</th>
              <th class="px-4 py-3">Events</th>
              <th class="px-4 py-3">Maps</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={session <- @sessions} class="border-t border-white/5 hover:bg-white/5">
              <td class="px-4 py-2">
                <.link
                  navigate={~p"/dashboard/games/#{@current_game.slug}/sessions/#{session.session_id}"}
                  class="text-cyan-300"
                >
                  {session.session_id}
                </.link>
              </td>
              <td class="px-4 py-2">{player_name(session)}</td>
              <td class="px-4 py-2">{session.platform || "—"}</td>
              <td class="px-4 py-2">{session.app_version || "—"}</td>
              <td class="px-4 py-2 text-slate-400">{format_dt(session.started_at)}</td>
              <td class="px-4 py-2">{format_duration_ms(duration_ms(session))}</td>
              <td class="px-4 py-2">{session.event_count}</td>
              <td class="px-4 py-2 text-slate-300">{Enum.join(session.maps || [], ", ")}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </Layouts.app>
    """
  end

  defp load(socket) do
    sessions =
      Sessions.list_game_sessions(socket.assigns.current_game.id,
        player: socket.assigns.filter_player,
        platform: socket.assigns.filter_platform,
        from: parse_date(socket.assigns.filter_from, :start),
        to: parse_date(socket.assigns.filter_to, :end)
      )

    assign(socket, sessions: sessions, page_title: "Sessions")
  end

  defp player_name(%{player: %{install_id: id}}) when is_binary(id), do: id
  defp player_name(_), do: "—"

  defp duration_ms(session) do
    DateTime.diff(session.last_event_at, session.started_at, :millisecond)
  end

  defp parse_date("", _), do: nil

  defp parse_date(value, :start) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> DateTime.new!(date, ~T[00:00:00], "Etc/UTC")
      _ -> nil
    end
  end

  defp parse_date(value, :end) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date |> Date.add(1) |> DateTime.new!(~T[00:00:00], "Etc/UTC")
      _ -> nil
    end
  end

  defp parse_date(_, _), do: nil
end
