defmodule Chronogame.Players.Insights do
  @moduledoc """
  Per-game player counts and device/version breakdowns.

  Counts unique players, not events. Latest known attributes live on the
  `players` row. Opted-out and deleted (anonymized) players are excluded.
  """

  import Ecto.Query, warn: false
  alias Chronogame.Repo
  alias Chronogame.Players.Player

  @ranges %{
    "24h" => 1,
    "7d" => 7,
    "14d" => 14,
    "30d" => 30,
    "90d" => 90,
    "all" => nil
  }

  @filter_keys ~w(device_model device_type device_tier platform os os_name os_version app_version content_version)

  def ranges, do: ["24h", "7d", "14d", "30d", "90d", "all"]

  def filter_keys, do: @filter_keys

  def snapshot(game_id, opts \\ []) do
    range = normalize_range(Keyword.get(opts, :range, "7d"))
    filters = normalize_filters(Keyword.get(opts, :filters, %{}))
    now = DateTime.utc_now()
    window = range_window(range, now)

    base = eligible_players(game_id, filters)
    all_time = count_players(base)
    in_range = apply_window(base, window)
    range_total = count_players(in_range)

    {new_players, returning_players} = new_vs_returning(in_range, window)

    %{
      range: range,
      filters: filters,
      window: window,
      all_time: all_time,
      range_total: range_total,
      new_players: new_players,
      returning_players: returning_players,
      breakdowns: %{
        device: breakdown(windowed(game_id, filters, window, "device_model"), :device),
        device_tier: breakdown(windowed(game_id, filters, window, "device_tier"), :device_tier),
        platform: breakdown(windowed(game_id, filters, window, "platform"), :platform),
        os: breakdown(windowed(game_id, filters, window, "os"), :os),
        app_version: breakdown(windowed(game_id, filters, window, "app_version"), :app_version),
        content_version:
          breakdown(windowed(game_id, filters, window, "content_version"), :content_version)
      },
      version_trend: version_trend(game_id, filters, window, range)
    }
  end

  def normalize_range(range) when range in ["24h", "7d", "14d", "30d", "90d", "all"], do: range
  def normalize_range(_), do: "7d"

  def normalize_filters(filters) when is_map(filters) do
    filters
    |> stringify_keys()
    |> Map.take(@filter_keys)
    |> Enum.reduce(%{}, fn {key, value}, acc ->
      value = value |> to_string() |> String.trim()

      if value == "" do
        acc
      else
        Map.put(acc, key, value)
      end
    end)
  end

  def normalize_filters(_), do: %{}

  defp stringify_keys(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {to_string(k), v}
    end)
  end

  defp range_window("all", now), do: %{since: nil, until: now, days: nil}

  defp range_window("24h", now) do
    %{since: DateTime.add(now, -24, :hour), until: now, days: 1}
  end

  defp range_window(range, now) do
    days = Map.fetch!(@ranges, range)
    %{since: DateTime.add(now, -days, :day), until: now, days: days}
  end

  defp eligible_players(game_id, filters) do
    query =
      from p in Player,
        where: p.game_id == ^game_id and p.analytics_opt_out == false and is_nil(p.anonymized_at)

    apply_filters(query, filters)
  end

  defp windowed(game_id, filters, window, except_key) do
    filters = Map.delete(filters, except_key)
    game_id |> eligible_players(filters) |> apply_window(window)
  end

  defp apply_window(query, %{since: nil}), do: query

  defp apply_window(query, %{since: since, until: until_dt}) do
    from p in query, where: p.last_seen_at >= ^since and p.last_seen_at <= ^until_dt
  end

  defp apply_filters(query, filters) do
    Enum.reduce(filters, query, fn
      {"platform", value}, q ->
        from p in q, where: p.platform == ^value

      {"device_tier", value}, q ->
        from p in q, where: p.device_tier == ^value

      {"app_version", value}, q ->
        from p in q, where: p.app_version == ^value

      {"content_version", value}, q ->
        from p in q, where: p.content_version == ^value

      {"device_model", value}, q ->
        from p in q,
          where:
            fragment(
              "COALESCE(NULLIF(?, ''), NULLIF(?, ''), '(unknown)')",
              p.device_model,
              p.device_type
            ) ==
              ^value

      {"device_type", value}, q ->
        from p in q, where: p.device_type == ^value

      {"os_name", value}, q ->
        from p in q, where: p.os_name == ^value

      {"os_version", value}, q ->
        from p in q, where: p.os_version == ^value

      {"os", value}, q ->
        from p in q,
          where:
            fragment(
              """
              CASE
                WHEN NULLIF(?, '') IS NOT NULL AND NULLIF(?, '') IS NOT NULL THEN ? || ' ' || ?
                WHEN NULLIF(?, '') IS NOT NULL THEN ?
                WHEN NULLIF(?, '') IS NOT NULL THEN ?
                ELSE '(unknown)'
              END
              """,
              p.os_name,
              p.os_version,
              p.os_name,
              p.os_version,
              p.os_version,
              p.os_version,
              p.os_name,
              p.os_name
            ) == ^value

      _, q ->
        q
    end)
  end

  defp count_players(query) do
    Repo.one(from p in query, select: count(p.id)) || 0
  end

  defp new_vs_returning(_query, %{since: nil} = _window) do
    {0, 0}
  end

  defp new_vs_returning(query, %{since: since}) do
    new_players =
      Repo.one(from p in query, where: p.first_seen_at >= ^since, select: count(p.id)) || 0

    total = count_players(query)
    {new_players, max(total - new_players, 0)}
  end

  defp breakdown(query, :device) do
    from(p in query,
      group_by:
        fragment(
          "COALESCE(NULLIF(?, ''), NULLIF(?, ''), '(unknown)')",
          p.device_model,
          p.device_type
        ),
      order_by: [desc: count(p.id)],
      select: {
        fragment(
          "COALESCE(NULLIF(?, ''), NULLIF(?, ''), '(unknown)')",
          p.device_model,
          p.device_type
        ),
        count(p.id)
      }
    )
    |> Repo.all()
    |> Enum.map(fn {value, count} ->
      %{value: value, count: count, filter_key: "device_model"}
    end)
  end

  defp breakdown(query, :os) do
    from(p in query,
      group_by:
        fragment(
          """
          CASE
            WHEN NULLIF(?, '') IS NOT NULL AND NULLIF(?, '') IS NOT NULL THEN ? || ' ' || ?
            WHEN NULLIF(?, '') IS NOT NULL THEN ?
            WHEN NULLIF(?, '') IS NOT NULL THEN ?
            ELSE '(unknown)'
          END
          """,
          p.os_name,
          p.os_version,
          p.os_name,
          p.os_version,
          p.os_version,
          p.os_version,
          p.os_name,
          p.os_name
        ),
      order_by: [desc: count(p.id)],
      select: {
        fragment(
          """
          CASE
            WHEN NULLIF(?, '') IS NOT NULL AND NULLIF(?, '') IS NOT NULL THEN ? || ' ' || ?
            WHEN NULLIF(?, '') IS NOT NULL THEN ?
            WHEN NULLIF(?, '') IS NOT NULL THEN ?
            ELSE '(unknown)'
          END
          """,
          p.os_name,
          p.os_version,
          p.os_name,
          p.os_version,
          p.os_version,
          p.os_version,
          p.os_name,
          p.os_name
        ),
        count(p.id)
      }
    )
    |> Repo.all()
    |> Enum.map(fn {value, count} -> %{value: value, count: count, filter_key: "os"} end)
  end

  defp breakdown(query, field)
       when field in [:device_tier, :platform, :app_version, :content_version] do
    from(p in query,
      group_by: fragment("COALESCE(NULLIF(?, ''), '(unknown)')", field(p, ^field)),
      order_by: [desc: count(p.id)],
      select: {fragment("COALESCE(NULLIF(?, ''), '(unknown)')", field(p, ^field)), count(p.id)}
    )
    |> Repo.all()
    |> Enum.map(fn {value, count} ->
      %{value: value, count: count, filter_key: Atom.to_string(field)}
    end)
  end

  defp version_trend(game_id, filters, window, range) do
    bucket_sql = if range == "24h", do: "1 hour", else: "1 day"
    since = window.since || DateTime.add(window.until, -90, :day)

    {filter_sql, filter_params} = trend_filter_sql(filters)

    sql = """
    SELECT
      time_bucket(INTERVAL '#{bucket_sql}', e.time) AS bucket,
      COALESCE(NULLIF(e.app_version, ''), '(unknown)') AS app_version,
      COUNT(DISTINCT e.player_id)::bigint AS players
    FROM events e
    INNER JOIN players p ON p.id = e.player_id
    WHERE e.game_id = $1::uuid
      AND e.time >= $2
      AND e.time <= $3
      AND p.analytics_opt_out = FALSE
      AND p.anonymized_at IS NULL
      #{filter_sql}
    GROUP BY 1, 2
    ORDER BY 1 ASC, 2 ASC
    """

    params = [dump_uuid(game_id), since, window.until] ++ filter_params
    %{rows: rows} = Repo.query!(sql, params)

    points =
      Enum.map(rows, fn [bucket, version, count] ->
        %{bucket: bucket, app_version: version, count: count}
      end)

    versions =
      points
      |> Enum.map(& &1.app_version)
      |> Enum.uniq()
      |> Enum.sort()

    buckets =
      points
      |> Enum.map(& &1.bucket)
      |> Enum.uniq()

    %{versions: versions, buckets: buckets, points: points}
  end

  defp trend_filter_sql(filters) do
    {clauses, params, _idx} =
      Enum.reduce(filters, {[], [], 4}, fn {key, value}, {clauses, params, idx} ->
        {clause, extra} = trend_clause(key, idx)
        {clauses ++ [clause], params ++ [value | extra], idx + 1 + length(extra)}
      end)

    sql =
      clauses
      |> Enum.map(&"AND #{&1}")
      |> Enum.join("\n")

    {sql, params}
  end

  defp trend_clause("platform", idx), do: {"p.platform = $#{idx}", []}
  defp trend_clause("device_tier", idx), do: {"p.device_tier = $#{idx}", []}
  defp trend_clause("app_version", idx), do: {"p.app_version = $#{idx}", []}
  defp trend_clause("content_version", idx), do: {"p.content_version = $#{idx}", []}
  defp trend_clause("device_type", idx), do: {"p.device_type = $#{idx}", []}
  defp trend_clause("os_name", idx), do: {"p.os_name = $#{idx}", []}
  defp trend_clause("os_version", idx), do: {"p.os_version = $#{idx}", []}

  defp trend_clause("device_model", idx) do
    {"COALESCE(NULLIF(p.device_model, ''), NULLIF(p.device_type, ''), '(unknown)') = $#{idx}", []}
  end

  defp trend_clause("os", idx) do
    clause = """
    CASE
      WHEN NULLIF(p.os_name, '') IS NOT NULL AND NULLIF(p.os_version, '') IS NOT NULL
        THEN p.os_name || ' ' || p.os_version
      WHEN NULLIF(p.os_version, '') IS NOT NULL THEN p.os_version
      WHEN NULLIF(p.os_name, '') IS NOT NULL THEN p.os_name
      ELSE '(unknown)'
    END = $#{idx}
    """

    {clause, []}
  end

  defp dump_uuid(value) do
    {:ok, dumped} = Ecto.UUID.dump(value)
    dumped
  end
end
