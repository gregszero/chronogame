defmodule Chronogame.Experiments do
  @moduledoc """
  Per-game A/B experiments: admin CRUD, sticky assignment, exposure, and results.
  """

  import Ecto.Query, warn: false

  alias Chronogame.Repo
  alias Chronogame.Analytics.Event
  alias Chronogame.Players
  alias Chronogame.Players.Player

  alias Chronogame.Experiments.{
    Assigner,
    Assignment,
    Experiment,
    Exposure,
    Metrics,
    Stats,
    Variant
  }

  @builtin_events ~w(experiment_exposure experiment_error)

  def builtin_event_name, do: "experiment_exposure"
  def builtin_event_names, do: @builtin_events
  def builtin_event?(name) when is_binary(name), do: name in @builtin_events
  def builtin_event?(_), do: false

  def list_experiments(game_id) do
    Repo.all(
      from e in Experiment,
        where: e.game_id == ^game_id,
        order_by: [desc: e.inserted_at],
        preload: [:variants]
    )
  end

  def get_experiment!(game_id, id) do
    Repo.one!(
      from e in Experiment,
        where: e.game_id == ^game_id and e.id == ^id,
        preload: [variants: ^from(v in Variant, order_by: [asc: v.key])]
    )
  end

  def get_experiment_by_key(game_id, key) when is_binary(key) do
    Repo.one(
      from e in Experiment,
        where: e.game_id == ^game_id and e.key == ^key,
        preload: [variants: ^from(v in Variant, order_by: [asc: v.key])]
    )
  end

  def change_experiment(%Experiment{} = experiment, attrs \\ %{}) do
    Experiment.changeset(experiment, attrs)
  end

  def create_experiment(game, attrs, variants) when is_list(variants) do
    attrs =
      attrs
      |> stringify_keys()
      |> Map.put("game_id", game.id)
      |> Map.put_new("status", "draft")
      |> Map.put_new("assignment_version", 1)
      |> Map.put_new("primary_metrics", Metrics.default_keys())

    Repo.transact(fn ->
      with {:ok, experiment} <- %Experiment{} |> Experiment.changeset(attrs) |> Repo.insert(),
           {:ok, _} <- replace_variants(experiment, variants) do
        {:ok, get_experiment!(game.id, experiment.id)}
      end
    end)
  end

  def update_experiment(%Experiment{} = experiment, attrs, variants \\ nil) do
    experiment = Repo.preload(experiment, :variants)
    attrs = stringify_keys(attrs)

    Repo.transact(fn ->
      bump? = assignment_affecting_change?(experiment, attrs, variants)

      attrs =
        if bump? do
          Map.put(attrs, "assignment_version", (experiment.assignment_version || 1) + 1)
        else
          attrs
        end

      with {:ok, updated} <- experiment |> Experiment.changeset(attrs) |> Repo.update(),
           {:ok, _} <- maybe_replace_variants(updated, variants) do
        {:ok, get_experiment!(updated.game_id, updated.id)}
      end
    end)
  end

  def set_status(%Experiment{} = experiment, status)
      when status in ["draft", "running", "stopped"] do
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    attrs =
      case status do
        "running" ->
          %{
            "status" => "running",
            "started_at" => experiment.started_at || now,
            "stopped_at" => nil
          }

        "stopped" ->
          %{"status" => "stopped", "stopped_at" => now}

        "draft" ->
          %{"status" => "draft"}
      end

    update_experiment(experiment, attrs)
  end

  def assign_player(game, player_id, opts \\ []) do
    player_id = normalize_player_id(player_id)

    cond do
      is_nil(player_id) ->
        {:error, :missing_player_id}

      true ->
        player = Players.get_player_by_install(game.id, player_id)
        opted_out? = player && player.analytics_opt_out

        experiments =
          Repo.all(
            from e in Experiment,
              where: e.game_id == ^game.id and e.status == "running",
              preload: [variants: ^from(v in Variant, order_by: [asc: v.key])]
          )

        assignments =
          Enum.flat_map(experiments, fn experiment ->
            assign_one(game, experiment, player_id, opted_out?, opts)
          end)

        {:ok,
         %{
           player_id: player_id,
           opted_out: opted_out? == true,
           experiments: assignments
         }}
    end
  end

  def record_exposure_from_event(game, envelope) do
    payload = stringify_keys(envelope.payload || envelope[:payload] || %{})
    experiment_key = payload["experiment_key"] || payload["key"]
    variant_key = payload["variant_key"] || payload["variant"]
    version = parse_int(payload["assignment_version"])
    player_key = envelope.install_id || envelope[:install_id]
    exposed_at = envelope.time || envelope[:time] || DateTime.utc_now()
    event_id = envelope.event_id || envelope[:event_id]

    with true <- is_binary(experiment_key) and experiment_key != "",
         true <- is_binary(variant_key) and variant_key != "",
         true <- is_binary(player_key) and player_key != "",
         %Experiment{} = experiment <- get_experiment_by_key(game.id, experiment_key) do
      attrs = %{
        game_id: game.id,
        experiment_id: experiment.id,
        player_key: player_key,
        variant_key: variant_key,
        assignment_version: version || experiment.assignment_version,
        event_id: event_id,
        exposed_at: usec(exposed_at)
      }

      %Exposure{}
      |> Exposure.changeset(attrs)
      |> Repo.insert(on_conflict: :nothing, conflict_target: [:experiment_id, :player_key])
    else
      _ -> {:ok, nil}
    end
  end

  def results(game_id, experiment_id, opts \\ []) do
    experiment = get_experiment!(game_id, experiment_id)
    population = Keyword.get(opts, :population, :exposed)
    error_rows = error_rows(experiment)
    error_players = error_rows |> Enum.map(& &1.player_key) |> MapSet.new()
    members = population_members(experiment, population, error_players)
    events_by_player = events_for_members(game_id, members)
    metric_keys = metric_keys(experiment)
    error_counts = error_counts_by_variant(error_rows)

    variants =
      Enum.map(experiment.variants, fn variant ->
        variant_members = Enum.filter(members, &(&1.variant_key == variant.key))

        metrics =
          Enum.map(metric_keys, fn key ->
            summarize_metric(key, variant_members, events_by_player)
          end)

        %{
          key: variant.key,
          name: variant.name,
          weight: variant.weight,
          is_control: variant.is_control,
          sample_size: length(variant_members),
          error_count: Map.get(error_counts, variant.key, 0),
          metrics: metrics
        }
      end)

    control = Enum.find(variants, & &1.is_control) || List.first(variants)
    variants = Enum.map(variants, &attach_tests(&1, control, metric_keys))

    observed = Map.new(variants, fn variant -> {variant.key, variant.sample_size} end)
    weights = Map.new(experiment.variants, fn variant -> {variant.key, variant.weight} end)

    %{
      experiment: experiment,
      population: population,
      sample_size: length(members),
      excluded_opt_out: excluded_opt_out_count(experiment, population),
      excluded_errors: excluded_error_count(experiment, population, error_players),
      error_count: MapSet.size(error_players),
      variants: variants,
      srm: Stats.srm(observed, weights),
      metric_keys: metric_keys
    }
  end

  def delete_player_data(game_id, player_key) when is_binary(player_key) do
    Repo.delete_all(
      from a in Assignment, where: a.game_id == ^game_id and a.player_key == ^player_key
    )

    Repo.delete_all(
      from e in Exposure, where: e.game_id == ^game_id and e.player_key == ^player_key
    )

    :ok
  end

  def loupe_hint_params do
    %{
      "control" => %{
        "hint_cooldown_seconds" => 30,
        "starting_hint_balance" => 3,
        "hints_per_rank_up" => 1,
        "escalating_hint_steps" => [0, 1, 2]
      },
      "generous" => %{
        "hint_cooldown_seconds" => 15,
        "starting_hint_balance" => 5,
        "hints_per_rank_up" => 2,
        "escalating_hint_steps" => [0, 1]
      },
      "strict" => %{
        "hint_cooldown_seconds" => 60,
        "starting_hint_balance" => 2,
        "hints_per_rank_up" => 1,
        "escalating_hint_steps" => [1, 2, 3]
      }
    }
  end

  defp assign_one(_game, experiment, _player_id, true = _opted_out?, _opts) do
    case control_variant(experiment) do
      nil ->
        []

      variant ->
        [
          %{
            key: experiment.key,
            variant: variant.key,
            params: variant.params || %{},
            assignment_version: experiment.assignment_version
          }
        ]
    end
  end

  defp assign_one(game, experiment, player_id, _opted_out?, opts) do
    if Assigner.matches_targeting?(experiment, opts) do
      variant = resolve_variant(game, experiment, player_id, opts)

      if variant do
        [
          %{
            key: experiment.key,
            variant: variant.key,
            params: variant.params || %{},
            assignment_version: experiment.assignment_version
          }
        ]
      else
        []
      end
    else
      []
    end
  end

  defp resolve_variant(game, experiment, player_id, opts) do
    stored =
      Repo.get_by(Assignment, experiment_id: experiment.id, player_key: player_id)

    existing_variant =
      stored && Enum.find(experiment.variants, &(&1.key == stored.variant_key))

    variant =
      existing_variant || Assigner.choose_variant(player_id, experiment.key, experiment.variants)

    if variant do
      persist_assignment(game, experiment, player_id, variant, opts)
      variant
    else
      nil
    end
  end

  defp persist_assignment(game, experiment, player_id, variant, opts) do
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)

    attrs = %{
      game_id: game.id,
      experiment_id: experiment.id,
      player_key: player_id,
      variant_key: variant.key,
      assignment_version: experiment.assignment_version,
      platform: blank_to_nil(opt_value(opts, :platform, "platform")),
      app_version: blank_to_nil(opt_value(opts, :app_version, "app_version")),
      assigned_at: now
    }

    case Repo.get_by(Assignment, experiment_id: experiment.id, player_key: player_id) do
      nil ->
        %Assignment{}
        |> Assignment.changeset(attrs)
        |> Repo.insert(on_conflict: :nothing, conflict_target: [:experiment_id, :player_key])

      stored ->
        stored
        |> Assignment.changeset(%{
          variant_key: variant.key,
          assignment_version: experiment.assignment_version,
          platform: attrs.platform || stored.platform,
          app_version: attrs.app_version || stored.app_version
        })
        |> Repo.update()
    end
  end

  defp replace_variants(experiment, variants) do
    parsed = Enum.map(variants, &normalize_variant_attrs/1)

    with :ok <- validate_variants(parsed) do
      Repo.delete_all(from v in Variant, where: v.experiment_id == ^experiment.id)

      Enum.reduce_while(parsed, {:ok, []}, fn attrs, {:ok, acc} ->
        attrs = Map.put(attrs, "experiment_id", experiment.id)

        case %Variant{} |> Variant.changeset(attrs) |> Repo.insert() do
          {:ok, variant} -> {:cont, {:ok, [variant | acc]}}
          {:error, changeset} -> {:halt, {:error, changeset}}
        end
      end)
    end
  end

  defp maybe_replace_variants(_experiment, nil), do: {:ok, :unchanged}
  defp maybe_replace_variants(experiment, variants), do: replace_variants(experiment, variants)

  defp validate_variants(variants) do
    keys = Enum.map(variants, & &1["key"])
    controls = Enum.count(variants, &truthy?(&1["is_control"]))

    cond do
      length(variants) < 2 ->
        {:error, variant_error("add at least two variants")}

      Enum.any?(variants, fn v -> is_nil(v["key"]) or v["key"] == "" end) ->
        {:error, variant_error("each variant needs a key")}

      length(keys) != length(Enum.uniq(keys)) ->
        {:error, variant_error("variant keys must be unique")}

      controls != 1 ->
        {:error, variant_error("mark exactly one variant as control")}

      Enum.any?(variants, fn v -> not valid_params?(v["params"]) end) ->
        {:error, variant_error("variant params must be a JSON object")}

      true ->
        :ok
    end
  end

  defp valid_params?(params) when is_map(params), do: true

  defp valid_params?(params) when is_binary(params) do
    match?({:ok, map} when is_map(map), Jason.decode(params))
  end

  defp valid_params?(_), do: false

  defp variant_error(message) do
    %Variant{}
    |> Variant.changeset(%{})
    |> Ecto.Changeset.add_error(:key, message)
  end

  defp normalize_variant_attrs(attrs) do
    attrs = stringify_keys(attrs)

    params =
      case attrs["params"] do
        map when is_map(map) ->
          map

        json when is_binary(json) ->
          case Jason.decode(json) do
            {:ok, map} when is_map(map) -> map
            _ -> json
          end

        _ ->
          %{}
      end

    %{
      "key" => attrs["key"],
      "name" => attrs["name"] || attrs["key"],
      "weight" => parse_int(attrs["weight"]) || 1,
      "params" => params,
      "is_control" => truthy?(attrs["is_control"])
    }
  end

  defp assignment_affecting_change?(experiment, attrs, variants) do
    targeting_changed? =
      changed_field?(experiment, attrs, "targeting_platforms") or
        changed_field?(experiment, attrs, "targeting_min_app_version") or
        changed_field?(experiment, attrs, "targeting_max_app_version")

    variants_changed? =
      is_list(variants) and variant_signature(experiment.variants) != variant_signature(variants)

    targeting_changed? or variants_changed?
  end

  defp changed_field?(experiment, attrs, field) do
    if Map.has_key?(attrs, field) do
      current = Map.get(experiment, String.to_existing_atom(field))
      incoming = attrs[field]
      normalize_compare(current) != normalize_compare(incoming)
    else
      false
    end
  end

  defp normalize_compare(value) when is_list(value),
    do: value |> Enum.map(&to_string/1) |> Enum.map(&String.trim/1) |> Enum.sort()

  defp normalize_compare(value) when is_binary(value) do
    trimmed = String.trim(value)

    if String.contains?(trimmed, ",") do
      trimmed
      |> String.split(",", trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.sort()
    else
      trimmed
    end
  end

  defp normalize_compare(value), do: value

  defp variant_signature(variants) do
    variants
    |> Enum.map(fn variant ->
      attrs = if is_struct(variant), do: Map.from_struct(variant), else: stringify_keys(variant)

      %{
        key: to_string(attrs[:key] || attrs["key"] || ""),
        weight: parse_int(attrs[:weight] || attrs["weight"]) || 1,
        params: attrs[:params] || attrs["params"] || %{},
        is_control: truthy?(attrs[:is_control] || attrs["is_control"])
      }
    end)
    |> Enum.sort_by(& &1.key)
  end

  defp control_variant(experiment) do
    Enum.find(experiment.variants, & &1.is_control) ||
      Enum.find(experiment.variants, &(&1.key == "control"))
  end

  defp population_members(experiment, :itt, error_players) do
    from(a in Assignment,
      left_join: p in Player,
      on: p.game_id == a.game_id and p.install_id == a.player_key,
      where: a.experiment_id == ^experiment.id,
      where: is_nil(p.id) or (p.analytics_opt_out == false and is_nil(p.anonymized_at)),
      select: %{
        player_key: a.player_key,
        variant_key: a.variant_key,
        at: a.assigned_at
      }
    )
    |> Repo.all()
    |> reject_error_players(error_players)
  end

  defp population_members(experiment, _exposed, error_players) do
    from(e in Exposure,
      left_join: p in Player,
      on: p.game_id == e.game_id and p.install_id == e.player_key,
      where: e.experiment_id == ^experiment.id,
      where: is_nil(p.id) or (p.analytics_opt_out == false and is_nil(p.anonymized_at)),
      select: %{
        player_key: e.player_key,
        variant_key: e.variant_key,
        at: e.exposed_at
      }
    )
    |> Repo.all()
    |> reject_error_players(error_players)
  end

  defp reject_error_players(members, error_players) do
    Enum.reject(members, &MapSet.member?(error_players, &1.player_key))
  end

  defp error_rows(experiment) do
    since =
      experiment.started_at ||
        DateTime.add(DateTime.utc_now(), -365, :day)

    Repo.all(
      from e in Event,
        left_join: p in Player,
        on: p.game_id == e.game_id and p.install_id == e.install_id,
        where: e.game_id == ^experiment.game_id and e.name == "experiment_error",
        where: e.time >= ^since,
        where: fragment("? ->> 'experiment_key' = ?", e.payload, ^experiment.key),
        where: is_nil(p.id) or (p.analytics_opt_out == false and is_nil(p.anonymized_at)),
        select: %{
          player_key: e.install_id,
          variant_key: fragment("? ->> 'variant_key'", e.payload)
        }
    )
    |> Enum.uniq_by(& &1.player_key)
  end

  defp error_counts_by_variant(rows) do
    rows
    |> Enum.group_by(&(&1.variant_key || "unknown"))
    |> Map.new(fn {variant_key, grouped} -> {variant_key, length(grouped)} end)
  end

  defp excluded_error_count(experiment, :itt, error_players) do
    keys = MapSet.to_list(error_players)

    if keys == [] do
      0
    else
      Repo.one(
        from a in Assignment,
          where: a.experiment_id == ^experiment.id and a.player_key in ^keys,
          select: count(a.id)
      ) || 0
    end
  end

  defp excluded_error_count(experiment, _exposed, error_players) do
    keys = MapSet.to_list(error_players)

    if keys == [] do
      0
    else
      Repo.one(
        from e in Exposure,
          where: e.experiment_id == ^experiment.id and e.player_key in ^keys,
          select: count(e.id)
      ) || 0
    end
  end

  defp excluded_opt_out_count(experiment, :itt) do
    Repo.one(
      from a in Assignment,
        join: p in Player,
        on: p.game_id == a.game_id and p.install_id == a.player_key,
        where: a.experiment_id == ^experiment.id and p.analytics_opt_out == true,
        select: count(a.id)
    ) || 0
  end

  defp excluded_opt_out_count(experiment, _) do
    Repo.one(
      from e in Exposure,
        join: p in Player,
        on: p.game_id == e.game_id and p.install_id == e.player_key,
        where: e.experiment_id == ^experiment.id and p.analytics_opt_out == true,
        select: count(e.id)
    ) || 0
  end

  defp events_for_members(_game_id, []), do: %{}

  defp events_for_members(game_id, members) do
    keys = Enum.map(members, & &1.player_key)

    earliest =
      members
      |> Enum.map(&analysis_start(&1.at))
      |> Enum.min_by(&DateTime.to_unix(&1, :microsecond))

    events =
      Repo.all(
        from e in Event,
          where: e.game_id == ^game_id and e.install_id in ^keys and e.time >= ^earliest,
          order_by: [asc: e.time]
      )

    starts = Map.new(members, fn member -> {member.player_key, analysis_start(member.at)} end)

    events
    |> Enum.group_by(& &1.install_id)
    |> Map.new(fn {player_key, rows} ->
      started = starts[player_key]

      {player_key,
       Enum.filter(rows, fn event -> DateTime.compare(event.time, started) != :lt end)}
    end)
  end

  defp metric_keys(experiment) do
    keys = experiment.primary_metrics || []
    if keys == [], do: Metrics.default_keys(), else: keys
  end

  defp summarize_metric(key, members, events_by_player) do
    meta =
      Metrics.get(key) || %{key: key, name: key, kind: :mean, unit: "value", description: key}

    {values, conversions, n} =
      Enum.reduce(members, {[], 0, 0}, fn member, {vals, conv, count} ->
        events = Map.get(events_by_player, member.player_key, [])

        case Metrics.player_values(key, events) do
          {:value, value} -> {[value | vals], conv, count + 1}
          {:conversion, true} -> {vals, conv + 1, count + 1}
          {:conversion, false} -> {vals, conv, count + 1}
          :skip -> {vals, conv, count}
        end
      end)

    case meta.kind do
      :rate ->
        rate = if n > 0, do: conversions / n, else: nil
        ci = Stats.wilson_ci(conversions, n)

        %{
          key: key,
          name: meta.name,
          kind: :rate,
          unit: meta.unit,
          n: n,
          successes: conversions,
          value: rate,
          ci_low: ci.low,
          ci_high: ci.high,
          values: nil
        }

      _ ->
        ci = Stats.mean_ci(values)

        %{
          key: key,
          name: meta.name,
          kind: :mean,
          unit: meta.unit,
          n: n,
          successes: nil,
          value: Stats.mean(values),
          ci_low: ci.low,
          ci_high: ci.high,
          values: values
        }
    end
  end

  defp attach_tests(variant, control, metric_keys) do
    tests =
      Map.new(metric_keys, fn key ->
        metric = Enum.find(variant.metrics, &(&1.key == key))
        control_metric = control && Enum.find(control.metrics, &(&1.key == key))
        {key, compare_metric(metric, control_metric, variant.key == (control && control.key))}
      end)

    metrics =
      Enum.map(variant.metrics, fn metric ->
        Map.put(metric, :test, tests[metric.key])
      end)

    Map.put(variant, :metrics, metrics)
  end

  defp compare_metric(_metric, _control, true),
    do: %{test: "baseline", p_value: nil, significant: false, diff: 0.0}

  defp compare_metric(nil, _, _), do: %{test: nil, p_value: nil, significant: false, diff: nil}
  defp compare_metric(_, nil, _), do: %{test: nil, p_value: nil, significant: false, diff: nil}

  defp compare_metric(%{kind: :rate} = metric, control, _) do
    result =
      Stats.two_proportion_z(metric.successes, metric.n, control.successes, control.n)

    Map.put(result, :test, "two_proportion_z")
  end

  defp compare_metric(%{kind: :mean} = metric, control, _) do
    result = Stats.welch_t(metric.values || [], control.values || [])
    Map.put(result, :test, "welch_t")
  end

  defp stringify_keys(map) when is_map(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp stringify_keys(_), do: %{}

  defp normalize_player_id(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp normalize_player_id(_), do: nil

  defp parse_int(nil), do: nil
  defp parse_int(value) when is_integer(value), do: value

  defp parse_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp parse_int(_), do: nil

  defp truthy?(values) when is_list(values), do: Enum.any?(values, &truthy?/1)
  defp truthy?(value) when value in [true, "true", "1", 1, "on"], do: true
  defp truthy?(_), do: false

  defp opt_value(opts, atom_key, _string_key) when is_list(opts), do: Keyword.get(opts, atom_key)

  defp opt_value(opts, atom_key, string_key) when is_map(opts) do
    Map.get(opts, atom_key) || Map.get(opts, string_key)
  end

  defp opt_value(_, _, _), do: nil

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: to_string(value)

  defp usec(%DateTime{} = dt), do: %{dt | microsecond: {elem(dt.microsecond, 0), 6}}
  defp usec(_), do: DateTime.utc_now() |> DateTime.truncate(:microsecond)

  # Client event timestamps are often second-precision. Assignment uses
  # microseconds, so a same-second event must still count as post-assignment.
  defp analysis_start(%DateTime{} = dt), do: DateTime.truncate(dt, :second)
  defp analysis_start(_), do: DateTime.utc_now() |> DateTime.truncate(:second)
end
