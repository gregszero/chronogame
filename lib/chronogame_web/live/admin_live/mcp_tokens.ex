defmodule ChronogameWeb.AdminLive.MCPTokens do
  use ChronogameWeb, :live_view

  alias Chronogame.Games
  alias Chronogame.MCP

  @impl true
  def mount(_params, _session, socket) do
    {:ok, load(socket) |> assign(:created_token, nil)}
  end

  @impl true
  def handle_event("create", params, socket) do
    game_ids = List.wrap(params["game_ids"])
    name = params["name"] || "assistant"

    case MCP.create_token(socket.assigns.current_scope.admin, name, game_ids) do
      {:ok, token} ->
        {:noreply, socket |> assign(:created_token, token.raw_token) |> load()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not create token")}
    end
  end

  def handle_event("revoke", %{"id" => id}, socket) do
    token = Enum.find(socket.assigns.tokens, &(&1.id == id))
    if token, do: MCP.revoke_token(token)
    {:noreply, load(socket)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      games={@games}
      current_game={@current_game}
      game_scope="all"
      current_path={assigns[:current_path]}
      page_title="MCP tokens"
    >
      <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">MCP tokens</h2>
        <p class="mt-1 text-xs text-slate-500">
          Read-only tokens for `/mcp`. The raw token is shown once.
        </p>
        <form id="mcp-token-form" phx-submit="create" class="mt-4 space-y-3">
          <input
            type="text"
            name="name"
            placeholder="Token name"
            class="w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
          />
          <div class="space-y-1 text-sm">
            <label :for={game <- @games} class="flex items-center gap-2">
              <input type="checkbox" name="game_ids[]" value={game.id} />
              {game.name}
            </label>
          </div>
          <button class="rounded-xl bg-cyan-400 px-3 py-2 text-sm font-semibold text-slate-950">
            Create token
          </button>
        </form>
        <p
          :if={@created_token}
          class="mt-3 break-all rounded-xl bg-black/40 p-3 font-mono text-xs text-cyan-200"
        >
          {@created_token}
        </p>
      </section>

      <ul class="mt-4 space-y-2 text-sm">
        <li
          :for={token <- @tokens}
          class="flex items-center justify-between rounded-xl border border-white/10 bg-white/5 px-3 py-2"
        >
          <div>
            <p>{token.name} · {token.token_prefix}…</p>
            <p class="text-xs text-slate-500">
              {if token.revoked_at, do: "revoked", else: "active"} · {length(token.game_ids)} games
            </p>
          </div>
          <button
            :if={is_nil(token.revoked_at)}
            phx-click="revoke"
            phx-value-id={token.id}
            class="text-rose-300"
          >
            Revoke
          </button>
        </li>
      </ul>
    </Layouts.app>
    """
  end

  defp load(socket) do
    assign(socket, tokens: MCP.list_tokens(), games: Games.list_games())
  end
end
