defmodule ChronogameWeb.DashboardLive.Experiments do
  use ChronogameWeb, :live_view

  alias Chronogame.Experiments
  alias Chronogame.Experiments.Metrics

  @impl true
  def mount(_params, _session, socket) do
    {:ok, load(socket) |> assign(:form_errors, [])}
  end

  @impl true
  def handle_event("validate", params, socket) do
    {:noreply,
     socket
     |> assign(:form, to_form(experiment_params(params), as: "experiment"))
     |> assign(:variants, variant_params(params, socket.assigns.variants))}
  end

  def handle_event("add_variant", _params, socket) do
    variants =
      socket.assigns.variants ++
        [
          %{
            "key" => "variant_#{length(socket.assigns.variants) + 1}",
            "name" => "Variant #{length(socket.assigns.variants) + 1}",
            "weight" => "1",
            "params" => "{}",
            "is_control" => "false"
          }
        ]

    {:noreply, assign(socket, :variants, variants)}
  end

  def handle_event("remove_variant", %{"index" => index}, socket) do
    index = String.to_integer(index)
    variants = List.delete_at(socket.assigns.variants, index)
    {:noreply, assign(socket, :variants, variants)}
  end

  def handle_event("create", params, socket) do
    game = socket.assigns.current_game
    attrs = experiment_params(params)
    variants = variant_params(params, socket.assigns.variants)

    case Experiments.create_experiment(game, attrs, variants) do
      {:ok, experiment} ->
        {:noreply,
         socket
         |> put_flash(:info, "Created #{experiment.name}.")
         |> push_navigate(to: ~p"/dashboard/games/#{game.slug}/experiments/#{experiment.id}")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(:form, to_form(changeset, as: "experiment"))
         |> assign(:variants, variants)
         |> assign(:form_errors, changeset_errors(changeset))}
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
      page_title="Experiments"
    >
      <div class="grid min-w-0 gap-6 xl:grid-cols-[minmax(0,1.1fr)_minmax(0,0.9fr)]">
        <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <div class="flex items-center justify-between gap-3">
            <div>
              <h2 class="text-sm font-semibold">New experiment</h2>
              <p class="mt-1 text-xs text-slate-500">
                Draft stays hidden from clients. Running experiments assign players by sticky hash.
              </p>
            </div>
          </div>

          <.form
            for={@form}
            id="experiment-form"
            phx-change="validate"
            phx-submit="create"
            class="mt-4 space-y-3"
          >
            <div class="grid gap-3 md:grid-cols-2">
              <.input field={@form[:name]} label="Name" class={input_class()} />
              <.input field={@form[:key]} label="Key" class={input_class()} />
            </div>
            <.input
              field={@form[:description]}
              type="textarea"
              label="Description"
              class={textarea_class()}
            />
            <div class="grid gap-3 md:grid-cols-3">
              <.input
                field={@form[:targeting_platforms]}
                label="Platforms"
                placeholder="android, ios — blank = all"
                class={input_class()}
              />
              <.input
                field={@form[:targeting_min_app_version]}
                label="Min app version"
                class={input_class()}
              />
              <.input
                field={@form[:targeting_max_app_version]}
                label="Max app version"
                class={input_class()}
              />
            </div>
            <.input
              field={@form[:primary_metrics]}
              label="Primary metrics (comma separated)"
              class={input_class()}
            />
            <p class="text-xs text-slate-500">
              Built-in keys: {Enum.map_join(Metrics.list(), ", ", & &1.key)}
            </p>

            <div class="space-y-3">
              <div class="flex items-center justify-between">
                <h3 class="text-sm font-semibold">Variants</h3>
                <button
                  type="button"
                  id="add-variant"
                  phx-click="add_variant"
                  class="rounded-xl border border-white/10 px-3 py-1.5 text-xs text-cyan-200 hover:bg-white/5"
                >
                  Add variant
                </button>
              </div>

              <article
                :for={{variant, index} <- Enum.with_index(@variants)}
                id={"variant-#{index}"}
                class="rounded-xl border border-white/10 bg-black/20 p-3"
              >
                <div class="grid gap-3 md:grid-cols-4">
                  <.input
                    name={"variants[#{index}][key]"}
                    id={"variant-#{index}-key"}
                    label="Key"
                    value={variant["key"]}
                    class={input_class()}
                  />
                  <.input
                    name={"variants[#{index}][name]"}
                    id={"variant-#{index}-name"}
                    label="Name"
                    value={variant["name"]}
                    class={input_class()}
                  />
                  <.input
                    name={"variants[#{index}][weight]"}
                    id={"variant-#{index}-weight"}
                    type="number"
                    label="Weight"
                    value={variant["weight"]}
                    class={input_class()}
                  />
                  <div class="flex items-end pb-2">
                    <label class="flex items-center gap-2 text-sm text-slate-300">
                      <input type="hidden" name={"variants[#{index}][is_control]"} value="false" />
                      <input
                        type="checkbox"
                        id={"variant-#{index}-control"}
                        name={"variants[#{index}][is_control]"}
                        value="true"
                        checked={variant["is_control"] in [true, "true"]}
                        class="checkbox checkbox-sm"
                      /> Control
                    </label>
                  </div>
                </div>
                <.input
                  name={"variants[#{index}][params]"}
                  id={"variant-#{index}-params"}
                  type="textarea"
                  label="Params JSON"
                  value={variant["params"]}
                  class={textarea_class()}
                />
                <button
                  :if={length(@variants) > 2}
                  type="button"
                  phx-click="remove_variant"
                  phx-value-index={index}
                  class="text-xs text-rose-300"
                >
                  Remove variant
                </button>
              </article>
            </div>

            <p :for={error <- @form_errors} class="text-sm text-rose-300">{error}</p>

            <button
              id="create-experiment"
              class="rounded-xl bg-cyan-400 px-4 py-2 text-sm font-semibold text-slate-950 transition hover:bg-cyan-300"
            >
              Create draft
            </button>
          </.form>
        </section>

        <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
          <h2 class="text-sm font-semibold">Existing experiments</h2>
          <p :if={@experiments == []} class="mt-3 text-sm text-slate-500">
            No experiments yet. The first Loupe use case is hint difficulty.
          </p>
          <ul class="mt-3 space-y-2">
            <li :for={experiment <- @experiments}>
              <.link
                navigate={~p"/dashboard/games/#{@current_game.slug}/experiments/#{experiment.id}"}
                class="block rounded-xl px-3 py-3 hover:bg-white/5"
                id={"experiment-#{experiment.id}"}
              >
                <div class="flex items-center justify-between gap-3">
                  <div>
                    <p class="text-sm text-slate-100">{experiment.name}</p>
                    <p class="text-xs text-slate-500">
                      {experiment.key} · v{experiment.assignment_version} · {length(
                        experiment.variants
                      )} variants
                    </p>
                  </div>
                  <span class={status_class(experiment.status)}>{experiment.status}</span>
                </div>
              </.link>
            </li>
          </ul>
        </section>
      </div>
    </Layouts.app>
    """
  end

  defp load(socket) do
    game = socket.assigns.current_game
    params = Experiments.loupe_hint_params()

    assign(socket,
      experiments: Experiments.list_experiments(game.id),
      form: to_form(default_form(), as: "experiment"),
      variants: [
        %{
          "key" => "control",
          "name" => "Control",
          "weight" => "1",
          "params" => Jason.encode!(params["control"], pretty: true),
          "is_control" => "true"
        },
        %{
          "key" => "generous",
          "name" => "Generous hints",
          "weight" => "1",
          "params" => Jason.encode!(params["generous"], pretty: true),
          "is_control" => "false"
        }
      ]
    )
  end

  defp default_form do
    %{
      "name" => "Hint difficulty",
      "key" => "hint_difficulty",
      "description" =>
        "Loupe hint cooldown, starting balance, rank-up grants, and escalating steps.",
      "targeting_platforms" => "",
      "targeting_min_app_version" => "",
      "targeting_max_app_version" => "",
      "primary_metrics" => Enum.join(Metrics.default_keys(), ", ")
    }
  end

  defp experiment_params(%{"experiment" => params}), do: params
  defp experiment_params(params), do: Map.drop(params, ["variants", "_target"])

  defp variant_params(%{"variants" => variants}, _current) when is_map(variants) do
    variants
    |> Enum.sort_by(fn {index, _} -> String.to_integer(index) end)
    |> Enum.map(fn {_index, attrs} ->
      %{
        "key" => attrs["key"],
        "name" => attrs["name"],
        "weight" => attrs["weight"],
        "params" => attrs["params"],
        "is_control" => attrs["is_control"]
      }
    end)
  end

  defp variant_params(_params, current), do: current

  defp changeset_errors(changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(fn {message, _opts} -> message end)
    |> Enum.flat_map(fn {field, messages} ->
      Enum.map(messages, fn message -> "#{field} #{message}" end)
    end)
  end

  defp input_class do
    "w-full rounded-xl border border-white/10 bg-slate-950/70 px-3 py-2 text-sm text-slate-100 placeholder:text-slate-500"
  end

  defp textarea_class do
    input_class() <> " min-h-28 font-mono"
  end

  defp status_class("running"),
    do: "rounded-full bg-emerald-400/15 px-2 py-1 text-xs text-emerald-300"

  defp status_class("stopped"),
    do: "rounded-full bg-amber-400/15 px-2 py-1 text-xs text-amber-200"

  defp status_class(_), do: "rounded-full bg-white/10 px-2 py-1 text-xs text-slate-300"
end
