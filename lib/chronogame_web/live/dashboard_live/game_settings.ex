defmodule ChronogameWeb.DashboardLive.GameSettings do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Games

  @impl true
  def mount(_params, _session, socket) do
    {:ok, load(socket)}
  end

  @impl true
  def handle_event("rotate", %{"id" => id}, socket) do
    key = Enum.find(socket.assigns.keys, &(&1.id == id))
    {:ok, new_key} = Games.rotate_api_key(key)

    {:noreply,
     socket
     |> put_flash(:info, "Key rotated. Copy the new secret now.")
     |> assign(:created_key, new_key.raw_key)
     |> load()}
  end

  def handle_event("create_key", _params, socket) do
    {:ok, key} = Games.create_api_key(socket.assigns.current_game, "dashboard")

    {:noreply,
     socket
     |> put_flash(:info, "New API key created.")
     |> assign(:created_key, key.raw_key)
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
      page_title={"#{@current_game.name} settings"}
    >
      <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">Sentry DSN</h2>
        <p class="mt-2 break-all font-mono text-xs text-cyan-200">{@dsn}</p>
        <p class="mt-2 text-xs text-slate-500">
          Point the official Sentry SDK at this DSN. Native symbolication is not in v1.
        </p>
      </section>

      <section class="mt-4 rounded-2xl border border-white/10 bg-white/5 p-4">
        <div class="flex items-center justify-between">
          <h2 class="text-sm font-semibold">API keys</h2>
          <button
            phx-click="create_key"
            class="rounded-xl bg-cyan-400 px-3 py-2 text-sm font-semibold text-slate-950"
          >
            New key
          </button>
        </div>
        <p
          :if={@created_key}
          class="mt-3 break-all rounded-xl bg-black/40 p-3 font-mono text-xs text-cyan-200"
        >
          {@created_key}
        </p>
        <ul class="mt-4 space-y-2 text-sm">
          <li
            :for={key <- @keys}
            class="flex items-center justify-between rounded-xl bg-black/20 px-3 py-2"
          >
            <div>
              <p>{key.name} · {key.key_prefix}…</p>
              <p class="text-xs text-slate-500">
                {if key.revoked_at, do: "revoked #{format_dt(key.revoked_at)}", else: "active"}
              </p>
            </div>
            <button
              :if={is_nil(key.revoked_at)}
              phx-click="rotate"
              phx-value-id={key.id}
              class="text-cyan-300"
            >
              Rotate
            </button>
          </li>
        </ul>
      </section>
    </Layouts.app>
    """
  end

  defp load(socket) do
    game = socket.assigns.current_game
    uri = URI.parse(ChronogameWeb.Endpoint.url())
    host = if uri.port in [80, 443, nil], do: uri.host, else: "#{uri.host}:#{uri.port}"

    assign(socket,
      keys: Games.list_api_keys(game),
      created_key: socket.assigns[:created_key],
      dsn: Games.sentry_dsn(game, host)
    )
  end
end
