defmodule Chronogame.Analytics.Retention do
  @moduledoc """
  Cohort retention from stored first-seen rows and daily activity.

  Opted-out and deleted (anonymized) players are excluded. Experiment
  filters are applied only when an assignments table is present.
  """

  alias Chronogame.Repo

  @offsets [0, 1, 3, 7, 14, 30]
  @curve_offsets Enum.to_list(0..30)
  @experiment_tables ~w(experiment_assignments player_experiments experiments)

  def offsets, do: @offsets
  def curve_offsets, do: @curve_offsets

  def report(game_id, opts \\ []) when is_binary(game_id) do
    filters = normalize_opts(opts)
    ensure_activity_source(game_id, filters)
    experiment = experiment_source()
    rows = cohort_rows(game_id, filters, experiment)
    cohorts = Enum.map(rows, &decorate_cohort(&1, filters))
    curve = retention_curve(cohorts, filters)
    summary = summary_rates(cohorts)

    %{
      filters: filters,
      cohorts: cohorts,
      curve: curve,
      summary: summary,
      offsets: @offsets,
      experiment: experiment,
      country_available?: country_available?(game_id),
      total_players: Enum.reduce(cohorts, 0, &(&1.size + &2))
    }
  end

  def filter_options(game_id) when is_binary(game_id) do
    experiment = experiment_source()

    %{
      platforms: distinct_values(game_id, "platform"),
      app_versions: distinct_values(game_id, "app_version"),
      countries: distinct_values(game_id, "country"),
      variants: experiment_variants(game_id, experiment),
      experiment: experiment
    }
  end

  def overview(game_id \\ nil) do
    today = Date.utc_today()
    d1 = overview_for(game_id, Date.add(today, -1), 1)
    d7 = overview_for(game_id, Date.add(today, -7), 7)
    %{d1: d1, d7: d7}
  end

  defp overview_for(game_id, cohort_day, offset) do
    {game_sql, params} =
      if game_id do
        {"AND fs.game_id = $1::uuid",
         [dump_uuid(game_id), cohort_day, Date.add(cohort_day, offset)]}
      else
        {"", [cohort_day, Date.add(cohort_day, offset)]}
      end

    {day_idx, retain_idx} = if game_id, do: {2, 3}, else: {1, 2}

    sql = """
    WITH cohort AS (
      SELECT fs.player_id, fs.game_id
      FROM player_first_seen fs
      INNER JOIN players p ON p.id = fs.player_id
      WHERE fs.first_seen_on = $#{day_idx}
        AND COALESCE(p.analytics_opt_out, false) = false
        AND p.anonymized_at IS NULL
        #{game_sql}
    )
    SELECT
      COUNT(*)::bigint AS cohort_size,
      COUNT(*) FILTER (
        WHERE EXISTS (
          SELECT 1 FROM player_daily_activity a
          WHERE a.player_id = cohort.player_id
            AND a.game_id = cohort.game_id
            AND a.day = $#{retain_idx}
        )
      )::bigint AS retained
    FROM cohort
    """

    case Repo.query(sql, params) do
      {:ok, %{rows: [[size, retained]]}} ->
        size = to_int(size)
        retained = to_int(retained)

        %{
          cohort: size,
          retained: retained,
          rate: rate(retained, size)
        }

      _ ->
        %{cohort: 0, retained: 0, rate: 0.0}
    end
  end

  defp cohort_rows(game_id, filters, experiment) do
    {experiment_sql, experiment_params} = experiment_filter_sql(experiment, filters.variant, 8)
    grain_expr = grain_sql(filters.grain)
    retain_pred = retain_predicate(filters.mode)

    offset_selects =
      Enum.map_join(@curve_offsets, ",\n      ", fn offset ->
        """
        COUNT(DISTINCT c.player_id) FILTER (
          WHERE c.first_seen_on + #{offset} <= $7
        )::bigint AS m#{offset},
        COUNT(DISTINCT c.player_id) FILTER (
          WHERE c.first_seen_on + #{offset} <= $7
            AND #{retain_pred} #{offset})
        )::bigint AS d#{offset}
        """
      end)

    sql = """
    WITH cohort AS (
      SELECT
        fs.player_id,
        fs.first_seen_on,
        #{grain_expr} AS cohort_key,
        #{cohort_end_sql(filters.grain)} AS cohort_end
      FROM player_first_seen fs
      INNER JOIN players p ON p.id = fs.player_id AND p.game_id = fs.game_id
      #{experiment_join_sql(experiment)}
      WHERE fs.game_id = $1::uuid
        AND fs.first_seen_on >= $2
        AND fs.first_seen_on <= $3
        AND COALESCE(p.analytics_opt_out, false) = false
        AND p.anonymized_at IS NULL
        AND ($4::text IS NULL OR fs.platform = $4)
        AND ($5::text IS NULL OR fs.app_version = $5)
        AND ($6::text IS NULL OR fs.country = $6)
        #{experiment_sql}
    )
    SELECT
      c.cohort_key,
      MIN(c.cohort_end) AS cohort_end,
      COUNT(DISTINCT c.player_id)::bigint AS cohort_size,
      #{offset_selects}
    FROM cohort c
    GROUP BY c.cohort_key
    ORDER BY c.cohort_key DESC
    """

    params =
      [
        dump_uuid(game_id),
        filters.from,
        filters.to,
        filters.platform,
        filters.app_version,
        filters.country,
        filters.as_of
      ] ++ experiment_params

    %{columns: columns, rows: rows} = Repo.query!(sql, params)

    Enum.map(rows, fn row ->
      columns
      |> Enum.zip(row)
      |> Map.new()
    end)
  end

  defp decorate_cohort(row, filters) do
    key = to_date(row["cohort_key"])
    cohort_end = to_date(row["cohort_end"])
    size = to_int(row["cohort_size"])

    cells =
      Enum.map(@offsets, fn offset ->
        retained = to_int(row["d#{offset}"])
        mature = to_int(row["m#{offset}"])
        available? = mature > 0

        %{
          offset: offset,
          retained: retained,
          mature: mature,
          rate: if(available?, do: rate(retained, mature), else: nil),
          available?: available?
        }
      end)

    curve_cells =
      Enum.map(@curve_offsets, fn offset ->
        retained = to_int(row["d#{offset}"])
        mature = to_int(row["m#{offset}"])
        available? = mature > 0

        %{
          offset: offset,
          retained: retained,
          mature: mature,
          rate: if(available?, do: rate(retained, mature), else: nil),
          available?: available?
        }
      end)

    %{
      key: key,
      label: cohort_label(key, filters.grain),
      end_on: cohort_end,
      size: size,
      cells: cells,
      curve_cells: curve_cells
    }
  end

  defp retention_curve(cohorts, _filters) do
    Enum.map(@curve_offsets, fn offset ->
      {retained, cohort_size} =
        Enum.reduce(cohorts, {0, 0}, fn cohort, {ret_acc, size_acc} ->
          cell = Enum.find(cohort.curve_cells, &(&1.offset == offset))

          if cell && cell.available? do
            {ret_acc + cell.retained, size_acc + cell.mature}
          else
            {ret_acc, size_acc}
          end
        end)

      %{
        offset: offset,
        retained: retained,
        cohort: cohort_size,
        rate: if(cohort_size > 0, do: rate(retained, cohort_size), else: nil)
      }
    end)
  end

  defp summary_rates(cohorts) do
    Map.new([1, 3, 7, 14, 30], fn offset ->
      {retained, size} =
        Enum.reduce(cohorts, {0, 0}, fn cohort, {ret_acc, size_acc} ->
          cell = Enum.find(cohort.cells, &(&1.offset == offset))

          if cell && cell.available? do
            {ret_acc + cell.retained, size_acc + cell.mature}
          else
            {ret_acc, size_acc}
          end
        end)

      {offset, %{retained: retained, cohort: size, rate: rate(retained, size)}}
    end)
  end

  defp retain_predicate("rolling") do
    """
    EXISTS (
      SELECT 1 FROM player_daily_activity a
      WHERE a.game_id = $1::uuid
        AND a.player_id = c.player_id
        AND a.day >= c.first_seen_on +
    """
  end

  defp retain_predicate(_classic) do
    """
    EXISTS (
      SELECT 1 FROM player_daily_activity a
      WHERE a.game_id = $1::uuid
        AND a.player_id = c.player_id
        AND a.day = c.first_seen_on +
    """
  end

  defp grain_sql("week"), do: "(date_trunc('week', fs.first_seen_on::timestamp))::date"
  defp grain_sql(_), do: "fs.first_seen_on"

  defp cohort_end_sql("week"),
    do: "((date_trunc('week', fs.first_seen_on::timestamp))::date + 6)"

  defp cohort_end_sql(_), do: "fs.first_seen_on"

  defp cohort_label(date, "week") do
    "Week of #{Date.to_iso8601(date)}"
  end

  defp cohort_label(date, _), do: Date.to_iso8601(date)

  defp normalize_opts(opts) do
    as_of = Keyword.get(opts, :as_of, Date.utc_today())
    to = Keyword.get(opts, :to, as_of)
    from = Keyword.get(opts, :from, Date.add(to, -44))

    %{
      as_of: as_of,
      from: from,
      to: to,
      grain: normalize_grain(Keyword.get(opts, :grain, "day")),
      mode: normalize_mode(Keyword.get(opts, :mode, "classic")),
      platform: blank_to_nil(Keyword.get(opts, :platform)),
      app_version: blank_to_nil(Keyword.get(opts, :app_version)),
      country: blank_to_nil(Keyword.get(opts, :country)),
      variant: blank_to_nil(Keyword.get(opts, :variant))
    }
  end

  defp normalize_grain(value) when value in ["week", :week], do: "week"
  defp normalize_grain(_), do: "day"

  defp normalize_mode(value) when value in ["rolling", :rolling], do: "rolling"
  defp normalize_mode(_), do: "classic"

  defp distinct_values(game_id, column) when column in ["platform", "app_version", "country"] do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT DISTINCT #{column}
        FROM player_first_seen
        WHERE game_id = $1::uuid AND #{column} IS NOT NULL AND #{column} <> ''
        ORDER BY 1
        """,
        [dump_uuid(game_id)]
      )

    Enum.map(rows, fn [value] -> value end)
  end

  defp country_available?(game_id) do
    distinct_values(game_id, "country") != []
  end

  defp experiment_source do
    %{rows: tables} =
      Repo.query!(
        """
        SELECT table_name
        FROM information_schema.tables
        WHERE table_schema = 'public'
          AND table_name = ANY($1)
        """,
        [@experiment_tables]
      )

    tables
    |> Enum.map(fn [name] -> name end)
    |> Enum.find_value(&experiment_source_for_table/1)
  end

  defp experiment_source_for_table(table) do
    %{rows: columns} =
      Repo.query!(
        """
        SELECT column_name
        FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = $1
        """,
        [table]
      )

    names = MapSet.new(Enum.map(columns, fn [name] -> name end))

    variant_col =
      cond do
        MapSet.member?(names, "variant") -> "variant"
        MapSet.member?(names, "experiment_variant") -> "experiment_variant"
        MapSet.member?(names, "variant_key") -> "variant_key"
        true -> nil
      end

    cond do
      MapSet.member?(names, "player_key") and variant_col ->
        %{
          table: table,
          variant_col: variant_col,
          game_id?: MapSet.member?(names, "game_id"),
          player_key?: true
        }

      MapSet.member?(names, "player_id") and variant_col ->
        %{
          table: table,
          variant_col: variant_col,
          game_id?: MapSet.member?(names, "game_id"),
          player_key?: false
        }

      true ->
        nil
    end
  end

  defp experiment_join_sql(nil), do: ""

  defp experiment_join_sql(%{player_key?: true}) do
    """
    LEFT JOIN LATERAL (
      SELECT variant_key
      FROM experiment_assignments
      WHERE game_id = fs.game_id AND player_key = p.install_id
      ORDER BY assigned_at DESC
      LIMIT 1
    ) exp ON true
    """
  end

  defp experiment_join_sql(%{table: table, game_id?: true}) do
    "LEFT JOIN #{table} exp ON exp.player_id = fs.player_id AND exp.game_id = fs.game_id"
  end

  defp experiment_join_sql(%{table: table}) do
    "LEFT JOIN #{table} exp ON exp.player_id = fs.player_id"
  end

  defp experiment_filter_sql(nil, _variant, _idx), do: {"", []}
  defp experiment_filter_sql(_experiment, nil, _idx), do: {"", []}

  defp experiment_filter_sql(%{variant_col: col}, variant, idx) do
    {"AND exp.#{col} = $#{idx}::text", [variant]}
  end

  defp experiment_variants(_game_id, nil), do: []

  defp experiment_variants(game_id, %{table: table, variant_col: col, game_id?: true}) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT DISTINCT #{col}
        FROM #{table}
        WHERE game_id = $1::uuid AND #{col} IS NOT NULL
        ORDER BY 1
        """,
        [dump_uuid(game_id)]
      )

    Enum.map(rows, fn [value] -> value end)
  end

  defp experiment_variants(_game_id, %{table: table, variant_col: col}) do
    %{rows: rows} =
      Repo.query!("""
      SELECT DISTINCT #{col}
      FROM #{table}
      WHERE #{col} IS NOT NULL
      ORDER BY 1
      """)

    Enum.map(rows, fn [value] -> value end)
  end

  defp ensure_activity_source(game_id, filters) do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT COUNT(*) FROM player_daily_activity WHERE game_id = $1::uuid",
        [dump_uuid(game_id)]
      )

    if to_int(count) == 0 do
      fill_activity_from_cagg_or_events(game_id, filters)
    end

    :ok
  end

  defp fill_activity_from_cagg_or_events(game_id, _filters) do
    cagg_count =
      case Repo.query("SELECT COUNT(*) FROM daily_active_players WHERE game_id = $1::uuid", [
             dump_uuid(game_id)
           ]) do
        {:ok, %{rows: [[count]]}} -> to_int(count)
        _ -> 0
      end

    if cagg_count > 0 do
      Repo.query!(
        """
        INSERT INTO player_daily_activity (game_id, player_id, day)
        SELECT DISTINCT game_id, player_id, (bucket AT TIME ZONE 'UTC')::date
        FROM daily_active_players
        WHERE game_id = $1::uuid AND player_id IS NOT NULL
        ON CONFLICT DO NOTHING
        """,
        [dump_uuid(game_id)]
      )
    else
      Repo.query!(
        """
        INSERT INTO player_daily_activity (game_id, player_id, day)
        SELECT DISTINCT game_id, player_id, (time AT TIME ZONE 'UTC')::date
        FROM events
        WHERE game_id = $1::uuid AND player_id IS NOT NULL
        ON CONFLICT DO NOTHING
        """,
        [dump_uuid(game_id)]
      )
    end
  end

  defp rate(_retained, 0), do: 0.0
  defp rate(retained, size), do: Float.round(retained / size * 100, 1)

  defp to_int(nil), do: 0
  defp to_int(%Decimal{} = value), do: Decimal.to_integer(value)
  defp to_int(value) when is_integer(value), do: value
  defp to_int(value) when is_float(value), do: trunc(value)
  defp to_int(_), do: 0

  defp to_date(%Date{} = date), do: date
  defp to_date(%DateTime{} = dt), do: DateTime.to_date(dt)
  defp to_date(%NaiveDateTime{} = dt), do: NaiveDateTime.to_date(dt)
  defp to_date(value) when is_binary(value), do: Date.from_iso8601!(value)

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp dump_uuid(value) do
    {:ok, dumped} = Ecto.UUID.dump(value)
    dumped
  end
end
