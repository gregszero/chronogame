defmodule ChronogameWeb.DashboardLive.Games do
  use ChronogameWeb, :live_view

  alias Chronogame.Games

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       :form,
       to_form(%{"name" => "", "slug" => "", "platforms" => "android,ios,windows"}, as: "game")
     )
     |> assign(:created_key, nil)
     |> assign(:games, Games.list_games())}
  end

  @impl true
  def handle_event("validate", %{"game" => params}, socket) do
    {:noreply, assign(socket, :form, to_form(params, as: "game"))}
  end

  def handle_event("create", %{"game" => params}, socket) do
    case Games.create_game(params) do
      {:ok, game} ->
        key = List.first(game.api_keys)

        {:noreply,
         socket
         |> put_flash(
           :info,
           "Created #{game.name}. Copy the API key now; it will not be shown again."
         )
         |> assign(:created_key, key && key.raw_key)
         |> assign(:games, Games.list_games())
         |> assign(:form, to_form(%{"name" => "", "slug" => "", "platforms" => ""}, as: "game"))}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset))}
    end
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
      page_title="Games"
    >
      <div class="grid gap-6 lg:grid-cols-2">
        <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <h2 class="text-sm font-semibold">Create a game</h2>
          <.form
            for={@form}
            id="game-form"
            phx-change="validate"
            phx-submit="create"
            class="mt-4 space-y-3"
          >
            <.input field={@form[:name]} label="Name" />
            <.input field={@form[:slug]} label="Slug" />
            <.input field={@form[:platforms]} label="Platforms" />
            <button class="rounded-xl bg-cyan-400 px-4 py-2 text-sm font-semibold text-slate-950">Create game</button>
          </.form>
          <p
            :if={@created_key}
            class="mt-4 break-all rounded-xl bg-black/40 p-3 font-mono text-xs text-cyan-200"
          >
            {@created_key}
          </p>
        </section>

        <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <h2 class="text-sm font-semibold">Existing games</h2>
          <ul class="mt-3 space-y-2 text-sm">
            <li
              :for={game <- @games}
              class="flex items-center justify-between rounded-xl px-2 py-2 hover:bg-white/5"
            >
              <div>
                <p>{game.name}</p>
                <p class="text-xs text-slate-500">{game.slug} · {Enum.join(game.platforms, ", ")}</p>
              </div>
              <.link navigate={~p"/dashboard/games/#{game.slug}/settings"} class="text-cyan-300">Keys</.link>
            </li>
          </ul>
        </section>
      </div>
    </Layouts.app>
    """
  end
end
