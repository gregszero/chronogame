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

  def handle_event("save_client", %{"game" => params}, socket) do
    game = socket.assigns.current_game

    attrs = %{
      "cors_origins" => params["cors_origins"] || "",
      "strict_event_schema" => params["strict_event_schema"] in ["true", "on", true]
    }

    case Games.update_game(game, attrs) do
      {:ok, updated} ->
        {:noreply,
         socket
         |> put_flash(:info, "Client settings saved.")
         |> assign(:current_game, updated)
         |> load()}

      {:error, changeset} ->
        {:noreply, assign(socket, :client_form, to_form(changeset, as: "game"))}
    end
  end

  def handle_event("save_schema", %{"schema" => params}, socket) do
    case Games.upsert_event_schema(socket.assigns.current_game, params) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, "Event schema saved.")
         |> load()}

      {:error, changeset} ->
        {:noreply, assign(socket, :schema_form, to_form(changeset, as: "schema"))}
    end
  end

  def handle_event("delete_schema", %{"id" => id}, socket) do
    Games.delete_event_schema(socket.assigns.current_game.id, id)

    {:noreply,
     socket
     |> put_flash(:info, "Event schema removed.")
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
          SDKs can also fetch this from GET /api/v1/config with the game API key.
        </p>
      </section>

      <section class="mt-4 rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">Browser origins and schema</h2>
        <.form
          for={@client_form}
          id="client-settings-form"
          phx-submit="save_client"
          class="mt-4 space-y-3"
        >
          <.input
            field={@client_form[:cors_origins]}
            type="textarea"
            label="Allowed CORS origins (one per line)"
          />
          <.input
            field={@client_form[:strict_event_schema]}
            type="checkbox"
            label="Strict event schema (reject unknown events)"
          />
          <button class="rounded-xl bg-cyan-400 px-3 py-2 text-sm font-semibold text-slate-950">
            Save client settings
          </button>
        </.form>
        <p class="mt-2 text-xs text-slate-500">
          Native clients that omit Origin keep working. Browser builds such as CrazyGames must list their origins here.
          Wildcards: `https://*.game-files.crazygames.com` matches subdomains only, and `http://localhost:*` matches any port.
        </p>
      </section>

      <section class="mt-4 rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">Event schema registry</h2>
        <p class="mt-2 text-xs text-slate-500">
          Known event names and optional required payload properties. Unknown events are stored and flagged unless strict mode is on.
        </p>
        <.form
          for={@schema_form}
          id="schema-form"
          phx-submit="save_schema"
          class="mt-4 grid gap-3 md:grid-cols-3"
        >
          <.input field={@schema_form[:name]} label="Event name" />
          <.input field={@schema_form[:required_props]} label="Required props (comma separated)" />
          <div class="flex items-end">
            <button class="rounded-xl bg-cyan-400 px-3 py-2 text-sm font-semibold text-slate-950">
              Save schema
            </button>
          </div>
        </.form>
        <ul class="mt-4 space-y-2 text-sm">
          <li
            :for={schema <- @schemas}
            class="flex items-center justify-between rounded-xl bg-black/20 px-3 py-2"
          >
            <div>
              <p class="text-cyan-300">{schema.name}</p>
              <p class="text-xs text-slate-500">
                {if schema.required_props == [],
                  do: "no required props",
                  else: Enum.join(schema.required_props, ", ")}
              </p>
            </div>
            <button phx-click="delete_schema" phx-value-id={schema.id} class="text-rose-300">
              Remove
            </button>
          </li>
        </ul>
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
      dsn: Games.sentry_dsn(game, host),
      schemas: Games.list_event_schemas(game),
      client_form:
        to_form(
          %{
            "cors_origins" => Enum.join(game.cors_origins || [], "\n"),
            "strict_event_schema" => game.strict_event_schema || false
          },
          as: "game"
        ),
      schema_form: to_form(%{"name" => "", "required_props" => ""}, as: "schema")
    )
  end
end
