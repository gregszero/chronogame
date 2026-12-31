defmodule ChronogameWeb.DashboardLive.Feedback do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Feedback

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Chronogame.PubSub, "feedback:#{socket.assigns.current_game.id}")
    end

    {:ok, assign(socket, :entries, Feedback.list(socket.assigns.current_game.id))}
  end

  @impl true
  def handle_info({:new_feedback, entry}, socket) do
    {:noreply, assign(socket, :entries, [entry | socket.assigns.entries] |> Enum.take(50))}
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
      page_title="Feedback inbox"
    >
      <div class="space-y-3">
        <article :for={entry <- @entries} class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <div class="flex items-center justify-between text-sm">
            <p class="font-semibold text-cyan-300">Rating {entry.rating || "—"}</p>
            <p class="text-slate-500">{format_dt(entry.inserted_at)}</p>
          </div>
          <p class="mt-2 text-slate-100">{entry.body || "No comment"}</p>
          <p class="mt-2 text-xs text-slate-500">
            {entry.install_id || "anonymous"} · {entry.app_version || "unknown build"} · {entry.build}
          </p>
          <pre class="mt-2 overflow-x-auto rounded-lg bg-black/30 p-2 text-xs text-slate-400">{Jason.encode!(entry.context || %{})}</pre>
          <p :if={entry.screenshot_key} class="mt-2 text-xs">
            Screenshot:
            <a
              href={Feedback.screenshot_url(entry.screenshot_key)}
              class="text-cyan-300"
              target="_blank"
            >
              {entry.screenshot_key}
            </a>
          </p>
        </article>
      </div>
    </Layouts.app>
    """
  end
end
