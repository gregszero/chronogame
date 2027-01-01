defmodule ChronogameWeb.Layouts do
  @moduledoc """
  Layouts for the admin dashboard.
  """
  use ChronogameWeb, :html

  embed_templates "layouts/*"

  attr :flash, :map, required: true
  attr :current_scope, :map, default: nil
  attr :games, :list, default: []
  attr :current_game, :map, default: nil
  attr :game_scope, :string, default: "all"
  attr :page_title, :string, default: nil
  slot :inner_block, required: true

  def app(assigns) do
    unread =
      case Map.get(assigns, :current_game) do
        %{id: game_id} -> Chronogame.Feedback.unread_count(game_id)
        _ -> 0
      end

    assigns = assign(assigns, :feedback_unread, unread)

    ~H"""
    <div class="min-h-screen bg-[#070b16] text-slate-100">
      <div class="flex min-h-screen">
        <aside class="hidden lg:flex w-72 flex-col border-r border-white/10 bg-[#0b1224]/90 px-5 py-6">
          <a href={~p"/dashboard"} class="flex items-center gap-3">
            <div class="flex h-10 w-10 items-center justify-center rounded-2xl bg-cyan-400 text-slate-950 font-black">
              C
            </div>
            <div>
              <p class="text-sm font-semibold tracking-wide">Chronogame</p>
              <p class="text-xs text-slate-400">Game ops dashboard</p>
            </div>
          </a>

          <form action={~p"/dashboard"} method="get" class="mt-8">
            <label class="text-xs uppercase tracking-[0.2em] text-slate-500">Game</label>
            <select
              name="game"
              class="mt-2 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
              onchange="if(this.value==='all'){window.location='/dashboard'}else{window.location='/dashboard/games/'+this.value}"
            >
              <option value="all" selected={@game_scope == "all"}>All games</option>
              <option
                :for={game <- @games}
                value={game.slug}
                selected={@current_game && @current_game.slug == game.slug}
              >
                {game.name}
              </option>
            </select>
          </form>

          <nav class="mt-8 space-y-1 text-sm">
            <.nav_link href={scope_path(@current_game, "")} label="Overview" />
            <.nav_link href={scope_path(@current_game, "/events")} label="Live events" />
            <.nav_link
              :if={@current_game}
              href={~p"/dashboard/games/#{@current_game.slug}/explorer"}
              label="Event explorer"
            />
            <.nav_link
              :if={@current_game}
              href={~p"/dashboard/games/#{@current_game.slug}/retention"}
              label="Retention"
            />
            <.nav_link
              :if={@current_game}
              href={~p"/dashboard/games/#{@current_game.slug}/sessions"}
              label="Sessions"
            />
            <.nav_link
              :if={@current_game}
              href={~p"/dashboard/games/#{@current_game.slug}/performance"}
              label="Performance"
            />
            <.nav_link
              :if={@current_game}
              href={~p"/dashboard/games/#{@current_game.slug}/maps"}
              label="Maps"
            />
            <.nav_link
              :if={@current_game}
              href={~p"/dashboard/games/#{@current_game.slug}/experiments"}
              label="Experiments"
            />
            <.nav_link
              :if={@current_game}
              href={~p"/dashboard/games/#{@current_game.slug}/players"}
              label="Players"
            />
            <.nav_link
              :if={@current_game}
              href={~p"/dashboard/games/#{@current_game.slug}/issues"}
              label="Issues"
            />
            <.nav_link
              :if={@current_game}
              href={~p"/dashboard/games/#{@current_game.slug}/feedback"}
              label="Feedback"
              badge={@feedback_unread}
            />
            <.nav_link
              :if={@current_game}
              href={~p"/dashboard/games/#{@current_game.slug}/settings"}
              label="Game settings"
            />
            <.nav_link href={~p"/dashboard/games"} label="Manage games" />
            <.nav_link href={~p"/admin/dashboard"} label="LiveDashboard" />
            <.nav_link href={~p"/admin/oban"} label="Oban" />
          </nav>

          <div class="mt-auto pt-8 text-xs text-slate-500">
            <p :if={@current_scope && @current_scope.admin}>{@current_scope.admin.email}</p>
            <.link href={~p"/admins/settings"} class="mt-2 block text-slate-300 hover:text-white">Account</.link>
            <.link
              navigate={~p"/admins/settings/mcp"}
              class="mt-1 block text-slate-300 hover:text-white"
            >MCP tokens</.link>
            <.link
              href={~p"/admins/log-out"}
              method="delete"
              class="mt-1 block text-slate-300 hover:text-white"
            >
              Log out
            </.link>
          </div>
        </aside>

        <div class="min-w-0 flex-1">
          <header class="flex min-w-0 items-center justify-between gap-3 border-b border-white/10 px-4 py-4 lg:px-8">
            <div class="min-w-0">
              <p class="truncate text-xs uppercase tracking-[0.25em] text-cyan-300">
                {if @current_game, do: @current_game.name, else: "All games"}
              </p>
              <h1 class="truncate text-xl font-semibold">{@page_title || "Dashboard"}</h1>
            </div>
            <div class="shrink-0 lg:hidden">
              <.link href={~p"/admins/log-out"} method="delete" class="text-sm text-slate-300">Log out</.link>
            </div>
          </header>
          <main class="min-w-0 px-4 py-6 lg:px-8">
            {render_slot(@inner_block)}
          </main>
        </div>
      </div>
    </div>
    <.flash_group flash={@flash} />
    """
  end

  attr :href, :string, required: true
  attr :label, :string, required: true
  attr :badge, :integer, default: 0

  defp nav_link(assigns) do
    ~H"""
    <.link
      navigate={@href}
      class="flex items-center justify-between rounded-xl px-3 py-2 text-slate-300 hover:bg-white/5 hover:text-white transition"
    >
      <span>{@label}</span>
      <span
        :if={@badge > 0}
        id="feedback-unread-count"
        class="rounded-full bg-cyan-400 px-2 py-0.5 text-xs font-semibold text-slate-950"
      >
        {@badge}
      </span>
    </.link>
    """
  end

  defp scope_path(nil, ""), do: "/dashboard"
  defp scope_path(nil, "/events"), do: "/dashboard/events"
  defp scope_path(game, ""), do: "/dashboard/games/#{game.slug}"
  defp scope_path(game, suffix), do: "/dashboard/games/#{game.slug}#{suffix}"

  attr :flash, :map, required: true
  attr :id, :string, default: "flash-group"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />
    </div>
    """
  end

  def theme_toggle(assigns) do
    ~H"""
    <div></div>
    """
  end
end
