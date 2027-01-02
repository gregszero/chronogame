defmodule ChronogameWeb.Layouts do
  @moduledoc """
  Layouts for the admin dashboard.
  """
  use ChronogameWeb, :html

  alias ChronogameWeb.DashboardNav

  embed_templates "layouts/*"

  attr :flash, :map, required: true
  attr :current_scope, :map, default: nil
  attr :games, :list, default: []
  attr :current_game, :map, default: nil
  attr :game_scope, :string, default: "all"
  attr :page_title, :string, default: nil
  attr :current_path, :string, default: nil
  slot :inner_block, required: true

  def app(assigns) do
    game_id = assigns.current_game && assigns.current_game.id

    badges = %{
      feedback_unread: Chronogame.Feedback.unread_count(game_id),
      issues_open: Chronogame.Crashes.open_count(game_id)
    }

    groups = DashboardNav.groups(assigns.current_game, badges)

    breadcrumbs =
      DashboardNav.breadcrumbs(assigns.current_path, assigns.current_game, assigns.page_title)

    assigns =
      assigns
      |> assign(:nav_groups, groups)
      |> assign(:breadcrumbs, breadcrumbs)
      |> assign(:feedback_unread, badges.feedback_unread)
      |> assign(:issues_open, badges.issues_open)

    ~H"""
    <div class="min-h-screen bg-[#070b16] text-slate-100">
      <input id="mobile-nav-toggle" type="checkbox" class="peer/nav sr-only" />

      <div
        id="mobile-nav"
        class="fixed inset-0 z-40 hidden peer-checked/nav:block lg:hidden"
      >
        <label
          for="mobile-nav-toggle"
          class="absolute inset-0 bg-slate-950/70 backdrop-blur-sm"
          aria-label="Close menu"
        ></label>
        <aside class="relative flex h-full w-[min(20rem,88vw)] flex-col overflow-y-auto border-r border-white/10 bg-[#0b1224] px-5 py-6 shadow-2xl">
          <div class="mb-2 flex items-center justify-between">
            <.sidebar_brand />
            <label
              for="mobile-nav-toggle"
              id="mobile-nav-close"
              class="rounded-xl border border-white/10 p-2 text-slate-300 hover:bg-white/5 hover:text-white"
            >
              <.icon name="hero-x-mark" class="size-5" />
            </label>
          </div>
          <.game_switcher
            games={@games}
            current_game={@current_game}
            game_scope={@game_scope}
            current_path={@current_path}
            id="game-switcher-mobile"
          />
          <.sidebar_nav groups={@nav_groups} current_path={@current_path} id_prefix="mobile-nav" />
          <.sidebar_footer current_scope={@current_scope} />
        </aside>
      </div>

      <div class="flex min-h-screen">
        <aside
          id="dashboard-sidebar"
          class="sticky top-0 hidden h-screen w-72 shrink-0 flex-col overflow-y-auto border-r border-white/10 bg-[#0b1224]/90 px-5 py-6 lg:flex"
        >
          <.sidebar_brand />
          <.game_switcher
            games={@games}
            current_game={@current_game}
            game_scope={@game_scope}
            current_path={@current_path}
          />
          <.sidebar_nav groups={@nav_groups} current_path={@current_path} id_prefix="nav" />
          <.sidebar_footer current_scope={@current_scope} />
        </aside>

        <div class="min-w-0 flex-1">
          <header class="flex min-w-0 items-center justify-between gap-3 border-b border-white/10 px-4 py-4 lg:px-8">
            <div class="flex min-w-0 items-center gap-3">
              <button
                type="button"
                id="mobile-nav-open"
                phx-hook=".MobileNav"
                aria-controls="mobile-nav"
                aria-expanded="false"
                class="inline-flex rounded-xl border border-white/10 p-2 text-slate-200 hover:bg-white/5 lg:hidden"
              >
                <.icon name="hero-bars-3" class="size-5" />
                <span class="sr-only">Open menu</span>
              </button>
              <script :type={Phoenix.LiveView.ColocatedHook} name=".MobileNav">
                export default {
                  mounted() {
                    this.toggle = document.getElementById("mobile-nav-toggle")
                    this.onClick = () => {
                      if (!this.toggle) return
                      this.toggle.checked = !this.toggle.checked
                      this.el.setAttribute("aria-expanded", this.toggle.checked ? "true" : "false")
                    }
                    this.onKey = (event) => {
                      if (event.key === "Escape" && this.toggle && this.toggle.checked) {
                        this.toggle.checked = false
                        this.el.setAttribute("aria-expanded", "false")
                      }
                    }
                    this.el.addEventListener("click", this.onClick)
                    window.addEventListener("keydown", this.onKey)
                  },
                  destroyed() {
                    this.el.removeEventListener("click", this.onClick)
                    window.removeEventListener("keydown", this.onKey)
                  }
                }
              </script>
              <div class="min-w-0">
                <p class="truncate text-xs uppercase tracking-[0.25em] text-cyan-300">
                  {if @current_game, do: @current_game.name, else: "All games"}
                </p>
                <h1 class="truncate text-xl font-semibold">{@page_title || "Dashboard"}</h1>
                <nav
                  :if={length(@breadcrumbs) > 1}
                  id="dashboard-breadcrumbs"
                  aria-label="Breadcrumb"
                  class="mt-1 flex flex-wrap items-center gap-1 text-xs text-slate-400"
                >
                  <%= for {crumb, index} <- Enum.with_index(@breadcrumbs) do %>
                    <span :if={index > 0} class="text-slate-600">/</span>
                    <%= cond do %>
                      <% crumb.current? -> %>
                        <span class="text-slate-200">{crumb.label}</span>
                      <% crumb.href -> %>
                        <.link navigate={crumb.href} class="hover:text-white">{crumb.label}</.link>
                      <% true -> %>
                        <span>{crumb.label}</span>
                    <% end %>
                  <% end %>
                </nav>
              </div>
            </div>
            <div class="shrink-0 lg:hidden">
              <.link href={~p"/admins/log-out"} method="delete" class="text-sm text-slate-300">
                Log out
              </.link>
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

  defp sidebar_brand(assigns) do
    ~H"""
    <a href={~p"/dashboard"} class="flex items-center gap-3">
      <div class="flex h-10 w-10 items-center justify-center rounded-2xl bg-cyan-400 font-black text-slate-950">
        C
      </div>
      <div>
        <p class="text-sm font-semibold tracking-wide">Chronogame</p>
        <p class="text-xs text-slate-400">Game ops dashboard</p>
      </div>
    </a>
    """
  end

  attr :games, :list, required: true
  attr :current_game, :map, default: nil
  attr :game_scope, :string, default: "all"
  attr :current_path, :string, default: nil
  attr :id, :string, default: "game-switcher"

  defp game_switcher(assigns) do
    ~H"""
    <form action={~p"/dashboard"} method="get" class="mt-8">
      <label class="text-xs uppercase tracking-[0.2em] text-slate-500" for={@id}>Game</label>
      <select
        id={@id}
        name="game"
        class="mt-2 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm transition hover:border-white/20"
        onchange="if(this.value){window.location=this.value}"
      >
        <option
          value={DashboardNav.switch_href(@current_path, @current_game, "all")}
          selected={@game_scope == "all"}
        >
          All games
        </option>
        <option
          :for={game <- @games}
          value={DashboardNav.switch_href(@current_path, @current_game, game.slug)}
          selected={@current_game && @current_game.slug == game.slug}
        >
          {game.name}
        </option>
      </select>
    </form>
    """
  end

  attr :groups, :list, required: true
  attr :current_path, :string, default: nil
  attr :id_prefix, :string, required: true

  defp sidebar_nav(assigns) do
    ~H"""
    <nav id={"#{@id_prefix}-root"} class="mt-8 space-y-5 text-sm">
      <div :for={group <- @groups} id={"#{@id_prefix}-group-#{group.id}"}>
        <p
          :if={group.label}
          class="mb-2 px-3 text-[11px] font-semibold uppercase tracking-[0.22em] text-slate-500"
        >
          {group.label}
        </p>
        <div class="space-y-1">
          <.nav_link
            :for={item <- group.items}
            id={"#{@id_prefix}-#{item.id}"}
            href={item.href}
            label={item.label}
            active={DashboardNav.active?(@current_path, item)}
            badge={item.badge}
            badge_id={item.badge_id && "#{@id_prefix}-#{item.badge_id}"}
          />
        </div>
      </div>
    </nav>
    """
  end

  attr :current_scope, :map, default: nil

  defp sidebar_footer(assigns) do
    ~H"""
    <div class="mt-auto pt-8 text-xs text-slate-500">
      <p :if={@current_scope && @current_scope.admin}>{@current_scope.admin.email}</p>
      <.link navigate={~p"/admins/settings"} class="mt-2 block text-slate-300 hover:text-white">
        Admin
      </.link>
      <.link
        href={~p"/admins/log-out"}
        method="delete"
        class="mt-1 block text-slate-300 hover:text-white"
      >
        Log out
      </.link>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :href, :string, required: true
  attr :label, :string, required: true
  attr :active, :boolean, default: false
  attr :badge, :integer, default: 0
  attr :badge_id, :any, default: nil

  defp nav_link(assigns) do
    ~H"""
    <.link
      id={@id}
      navigate={@href}
      aria-current={@active && "page"}
      class={[
        "flex items-center justify-between rounded-xl px-3 py-2 transition",
        @active && "bg-cyan-400/15 text-white shadow-[inset_0_0_0_1px_rgba(34,211,238,0.25)]",
        !@active && "text-slate-300 hover:bg-white/5 hover:text-white"
      ]}
    >
      <span>{@label}</span>
      <span
        :if={@badge > 0}
        id={@badge_id}
        class="rounded-full bg-cyan-400 px-2 py-0.5 text-xs font-semibold text-slate-950"
      >
        {@badge}
      </span>
    </.link>
    """
  end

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
