defmodule ChronogameWeb.DashboardLive.Experiment do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Experiments
  alias Chronogame.Experiments.Metrics

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    {:ok, load(socket, id, :exposed)}
  end

  @impl true
  def handle_event("set_status", %{"status" => status}, socket) do
    case Experiments.set_status(socket.assigns.experiment, status) do
      {:ok, experiment} ->
        {:noreply,
         socket
         |> put_flash(:info, "Experiment is now #{experiment.status}.")
         |> load(experiment.id, socket.assigns.population)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not update status.")}
    end
  end

  def handle_event("population", %{"population" => population}, socket) do
    population = if population == "itt", do: :itt, else: :exposed
    {:noreply, load(socket, socket.assigns.experiment.id, population)}
  end

  def handle_event("save", params, socket) do
    attrs = params["experiment"] || %{}
    variants = variant_params(params, socket.assigns.variants)

    case Experiments.update_experiment(socket.assigns.experiment, attrs, variants) do
      {:ok, experiment} ->
        {:noreply,
         socket
         |> put_flash(:info, "Experiment saved.")
         |> load(experiment.id, socket.assigns.population)}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(:form, to_form(changeset, as: "experiment"))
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
      page_title={@experiment.name}
    >
      <div class="flex min-w-0 flex-wrap items-center justify-between gap-3">
        <div>
          <p class="text-xs uppercase tracking-[0.2em] text-slate-500">{@experiment.key}</p>
          <p class="mt-1 text-sm text-slate-400">
            Assignment version {@experiment.assignment_version} · {@experiment.status}
            <span :if={@experiment.started_at}> · started {format_dt(@experiment.started_at)}</span>
          </p>
        </div>
        <div class="flex flex-wrap gap-2">
          <button
            :if={@experiment.status != "running"}
            id="start-experiment"
            phx-click="set_status"
            phx-value-status="running"
            class="rounded-xl bg-cyan-400 px-3 py-2 text-sm font-semibold text-slate-950"
          >
            Start
          </button>
          <button
            :if={@experiment.status == "running"}
            id="stop-experiment"
            phx-click="set_status"
            phx-value-status="stopped"
            class="rounded-xl border border-white/10 px-3 py-2 text-sm text-amber-200"
          >
            Stop
          </button>
          <.link
            navigate={~p"/dashboard/games/#{@current_game.slug}/experiments"}
            class="rounded-xl border border-white/10 px-3 py-2 text-sm text-slate-300"
          >
            All experiments
          </.link>
        </div>
      </div>

      <div class="mt-6 grid min-w-0 gap-4 md:grid-cols-2 xl:grid-cols-4">
        <.stat_card
          label="Analysis population"
          value={@results.sample_size}
          hint={population_hint(@population)}
        />
        <.stat_card
          label="Opted-out excluded"
          value={@results.excluded_opt_out}
          hint="Players with analytics_opt_out"
        />
        <.stat_card
          label="Assignment errors"
          value={@results.error_count}
          hint={"#{@results.excluded_errors} excluded from this analysis"}
        />
        <.stat_card
          label="SRM"
          value={srm_label(@results.srm)}
          hint={srm_hint(@results.srm)}
        />
      </div>

      <section
        :if={@results.srm.mismatch}
        id="srm-alert"
        class="mt-4 rounded-2xl border border-rose-400/30 bg-rose-500/10 p-4 text-sm text-rose-100"
      >
        Sample ratio mismatch detected (p-value below 0.001). Check assignment, exposure logging, and targeting before trusting the metric tests.
      </section>

      <section
        :if={@results.error_count > 0}
        id="experiment-error-alert"
        class="mt-4 rounded-2xl border border-amber-400/30 bg-amber-500/10 p-4 text-sm text-amber-100"
      >
        {@results.error_count} player(s) logged experiment_error and fell back to control.
        They are excluded from the exposed-analysis set.
        <%= for variant <- @results.variants do %>
          <span class="ml-2 text-amber-50">{variant.name}: {variant.error_count}</span>
        <% end %>
      </section>

      <section class="mt-6 min-w-0 overflow-hidden rounded-2xl border border-white/10 bg-white/5 p-4">
        <div class="flex flex-wrap items-center justify-between gap-3">
          <div>
            <h2 class="text-sm font-semibold">Results</h2>
            <p class="mt-1 text-xs text-slate-500">
              Default analysis uses exposed players. Intent-to-treat uses assigned players.
              Players with experiment_error are excluded and counted per variant.
            </p>
          </div>
          <form id="population-form" phx-change="population">
            <select
              name="population"
              class="rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
            >
              <option value="exposed" selected={@population == :exposed}>Exposed players</option>
              <option value="itt" selected={@population == :itt}>Intent-to-treat (assigned)</option>
            </select>
          </form>
        </div>

        <div :for={metric_key <- @results.metric_keys} class="mt-5 max-w-full overflow-x-auto">
          <h3 class="text-sm font-medium text-cyan-200">{metric_name(metric_key)}</h3>
          <table class="mt-2 w-full min-w-[32rem] text-left text-sm" id={"metric-#{metric_key}"}>
            <thead class="text-xs uppercase tracking-wide text-slate-500">
              <tr>
                <th class="py-2 pr-3">Variant</th>
                <th class="py-2 pr-3">n</th>
                <th class="py-2 pr-3">Errors</th>
                <th class="py-2 pr-3">Value</th>
                <th class="py-2 pr-3">95% CI</th>
                <th class="py-2 pr-3">vs control</th>
                <th class="py-2">p-value</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={variant <- @results.variants} class="border-t border-white/5">
                <% metric = Enum.find(variant.metrics, &(&1.key == metric_key)) %>
                <td class="py-2 pr-3">
                  {variant.name}
                  <span :if={variant.is_control} class="text-xs text-slate-500">control</span>
                </td>
                <td class="py-2 pr-3">{metric && metric.n}</td>
                <td class="py-2 pr-3">{variant.error_count}</td>
                <td class="py-2 pr-3">{format_metric(metric)}</td>
                <td class="py-2 pr-3">{format_ci(metric)}</td>
                <td class="py-2 pr-3">{format_diff(metric)}</td>
                <td class="py-2">{format_p(metric)}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section class="mt-6 rounded-2xl border border-white/10 bg-white/5 p-4">
        <h2 class="text-sm font-semibold">Configuration</h2>
        <.form for={@form} id="experiment-edit-form" phx-submit="save" class="mt-4 space-y-3">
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
            <.input field={@form[:targeting_platforms]} label="Platforms" class={input_class()} />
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
          <.input field={@form[:primary_metrics]} label="Primary metrics" class={input_class()} />

          <article
            :for={{variant, index} <- Enum.with_index(@variants)}
            class="rounded-xl border border-white/10 bg-black/20 p-3"
          >
            <div class="grid gap-3 md:grid-cols-4">
              <.input
                name={"variants[#{index}][key]"}
                id={"edit-variant-#{index}-key"}
                label="Key"
                value={variant["key"]}
                class={input_class()}
              />
              <.input
                name={"variants[#{index}][name]"}
                id={"edit-variant-#{index}-name"}
                label="Name"
                value={variant["name"]}
                class={input_class()}
              />
              <.input
                name={"variants[#{index}][weight]"}
                id={"edit-variant-#{index}-weight"}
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
              id={"edit-variant-#{index}-params"}
              type="textarea"
              label="Params JSON"
              value={variant["params"]}
              class={textarea_class()}
            />
          </article>

          <p :for={error <- @form_errors} class="text-sm text-rose-300">{error}</p>
          <button
            id="save-experiment"
            class="rounded-xl bg-cyan-400 px-4 py-2 text-sm font-semibold text-slate-950"
          >
            Save changes
          </button>
        </.form>
      </section>
    </Layouts.app>
    """
  end

  defp load(socket, id, population) do
    game = socket.assigns.current_game
    experiment = Experiments.get_experiment!(game.id, id)
    results = Experiments.results(game.id, experiment.id, population: population)

    assign(socket,
      experiment: experiment,
      population: population,
      results: results,
      form: to_form(form_attrs(experiment), as: "experiment"),
      variants: Enum.map(experiment.variants, &variant_form/1),
      form_errors: []
    )
  end

  defp form_attrs(experiment) do
    %{
      "name" => experiment.name,
      "key" => experiment.key,
      "description" => experiment.description || "",
      "targeting_platforms" => Enum.join(experiment.targeting_platforms || [], ", "),
      "targeting_min_app_version" => experiment.targeting_min_app_version || "",
      "targeting_max_app_version" => experiment.targeting_max_app_version || "",
      "primary_metrics" => Enum.join(experiment.primary_metrics || [], ", ")
    }
  end

  defp variant_form(variant) do
    %{
      "key" => variant.key,
      "name" => variant.name,
      "weight" => to_string(variant.weight),
      "params" => Jason.encode!(variant.params || %{}, pretty: true),
      "is_control" => if(variant.is_control, do: "true", else: "false")
    }
  end

  defp variant_params(%{"variants" => variants}, _current) when is_map(variants) do
    variants
    |> Enum.sort_by(fn {index, _} -> String.to_integer(index) end)
    |> Enum.map(fn {_index, attrs} -> attrs end)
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

  defp metric_name(key) do
    case Metrics.get(key) do
      %{name: name} -> name
      _ -> key
    end
  end

  defp population_hint(:itt), do: "Assigned players, excluding opt-out"
  defp population_hint(_), do: "Exposed players, excluding opt-out"

  defp srm_label(%{mismatch: true}), do: "Mismatch"
  defp srm_label(%{p_value: p}) when is_number(p), do: "OK"
  defp srm_label(_), do: "—"

  defp srm_hint(%{p_value: p, chi_square: chi}) when is_number(p) do
    "χ² #{format_number(chi)} · p #{format_number(p)}"
  end

  defp srm_hint(_), do: "Needs sample in at least two variants"

  defp format_metric(nil), do: "—"
  defp format_metric(%{value: nil}), do: "—"

  defp format_metric(%{kind: :rate, value: value}) do
    "#{format_number(value * 100)}%"
  end

  defp format_metric(%{value: value}), do: format_number(value)

  defp format_ci(%{ci_low: low, ci_high: high, kind: :rate})
       when is_number(low) and is_number(high) do
    "#{format_number(low * 100)}% – #{format_number(high * 100)}%"
  end

  defp format_ci(%{ci_low: low, ci_high: high}) when is_number(low) and is_number(high) do
    "#{format_number(low)} – #{format_number(high)}"
  end

  defp format_ci(_), do: "—"

  defp format_diff(%{test: %{test: "baseline"}}), do: "baseline"
  defp format_diff(%{test: %{diff: diff}}) when is_number(diff), do: format_number(diff)
  defp format_diff(_), do: "—"

  defp format_p(%{test: %{p_value: p, significant: true}}) when is_number(p) do
    "#{format_number(p)} · significant"
  end

  defp format_p(%{test: %{p_value: p}}) when is_number(p), do: format_number(p)
  defp format_p(_), do: "—"

  defp format_number(value) when is_float(value), do: :erlang.float_to_binary(value, decimals: 3)
  defp format_number(value) when is_integer(value), do: Integer.to_string(value)
  defp format_number(_), do: "—"
end
