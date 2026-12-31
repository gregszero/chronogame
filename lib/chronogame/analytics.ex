defmodule Chronogame.Analytics do
  @moduledoc """
  Event ingest, live queries, and dashboard aggregates.

  Raw events live in a Timescale hypertable and are never dropped by retention.
  """

  import Ecto.Query, warn: false
  alias Chronogame.Repo
  alias Chronogame.Analytics.Event
  alias Chronogame.Players

  @max_batch 100
  @pubsub Chronogame.PubSub

  def ingest_batch(game, payload) when is_map(payload) do
    events = extract_events(payload)
    batch_opt_out = truthy?(payload["analytics_opt_out"] || payload[:analytics_opt_out])

    cond do
      events == [] ->
        {:error, :empty_batch}

      length(events) > @max_batch ->
        {:error, :batch_too_large}

      true ->
        results = Enum.map(events, &ingest_one(game, &1, batch_opt_out))

        accepted = Enum.count(results, &match?({:ok, :accepted, _}, &1))
        duplicates = Enum.count(results, &match?({:ok, :duplicate, _}, &1))
        skipped = Enum.count(results, &match?({:ok, :opted_out, _}, &1))
        errors = for {:error, reason} <- results, do: reason

        {:ok,
         %{
           accepted: accepted,
           duplicates: duplicates,
           opted_out: skipped,
           errors: errors
         }}
    end
  end

  def ingest_one(game, raw, batch_opt_out \\ false) do
    server_now = DateTime.utc_now()

    with {:ok, envelope} <- normalize_event(raw, server_now),
         {:ok, status} <- claim_event_id(game.id, envelope.event_id, server_now) do
      case status do
        :duplicate ->
          {:ok, :duplicate, envelope.event_id}

        :claimed ->
          persist_claimed(game, envelope, batch_opt_out, server_now)
      end
    end
  end

  def list_recent_events(opts \\ []) do
    limit = Keyword.get(opts, :limit, 80)
    game_id = Keyword.get(opts, :game_id)
    name = Keyword.get(opts, :name)
    player = Keyword.get(opts, :player)
    since = Keyword.get(opts, :since, DateTime.add(DateTime.utc_now(), -6, :hour))

    query =
      from e in Event,
        where: e.time >= ^since,
        order_by: [desc: e.time],
        limit: ^limit,
        preload: [:game, :player]

    query = if game_id, do: from(e in query, where: e.game_id == ^game_id), else: query
    query = if name not in [nil, ""], do: from(e in query, where: e.name == ^name), else: query

    query =
      if player not in [nil, ""] do
        from e in query,
          left_join: p in assoc(e, :player),
          where:
            e.install_id == ^player or p.install_id == ^player or p.external_player_id == ^player
      else
        query
      end

    Repo.all(query)
  end

  def player_timeline(game_id, player_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)

    Repo.all(
      from e in Event,
        where: e.game_id == ^game_id and e.player_id == ^player_id,
        order_by: [desc: e.time],
        limit: ^limit
    )
  end

  def events_per_minute(game_id \\ nil) do
    since = DateTime.add(DateTime.utc_now(), -60, :second)

    query = from e in Event, where: e.time >= ^since, select: count(e.event_id)
    query = if game_id, do: from(e in query, where: e.game_id == ^game_id), else: query
    Repo.one(query) || 0
  end

  def hourly_series(game_id \\ nil, hours \\ 24) do
    since = DateTime.add(DateTime.utc_now(), -hours, :hour)

    query =
      from e in "events_per_game_hourly",
        where: e.bucket >= ^since,
        group_by: e.bucket,
        order_by: e.bucket,
        select: {e.bucket, sum(e.event_count)}

    query = filter_game(query, game_id)

    rows = Repo.all(query)

    if rows == [] do
      fallback_hourly(game_id, since)
    else
      Enum.map(rows, fn {bucket, count} -> %{bucket: bucket, count: to_int(count)} end)
    end
  end

  def daily_series(game_id \\ nil, days \\ 14) do
    since =
      DateTime.add(DateTime.utc_now(), -days, :day)
      |> DateTime.to_date()
      |> DateTime.new!(~T[00:00:00], "Etc/UTC")

    query =
      from e in "events_per_game_daily",
        where: e.bucket >= ^since,
        group_by: e.bucket,
        order_by: e.bucket,
        select: {e.bucket, sum(e.event_count)}

    query = filter_game(query, game_id)
    rows = Repo.all(query)

    if rows == [] do
      fallback_daily(game_id, since)
    else
      Enum.map(rows, fn {bucket, count} -> %{bucket: bucket, count: to_int(count)} end)
    end
  end

  def dau(game_id \\ nil, day \\ Date.utc_today()) do
    start = DateTime.new!(day, ~T[00:00:00], "Etc/UTC")
    stop = DateTime.add(start, 1, :day)
    distinct_players(game_id, start, stop)
  end

  def wau(game_id \\ nil),
    do: distinct_players(game_id, DateTime.add(DateTime.utc_now(), -7, :day), DateTime.utc_now())

  def mau(game_id \\ nil),
    do: distinct_players(game_id, DateTime.add(DateTime.utc_now(), -30, :day), DateTime.utc_now())

  def session_count(game_id \\ nil, days \\ 1) do
    since = DateTime.add(DateTime.utc_now(), -days, :day)

    query =
      from s in "daily_sessions",
        where: s.bucket >= ^since,
        select: count(s.session_id, :distinct)

    query = filter_game(query, game_id)

    case Repo.one(query) do
      n when is_integer(n) and n > 0 -> n
      _ -> fallback_sessions(game_id, since)
    end
  end

  def top_events(game_id \\ nil, days \\ 7, limit \\ 8) do
    since = DateTime.add(DateTime.utc_now(), -days, :day)

    query =
      from e in "event_names_daily",
        where: e.bucket >= ^since,
        group_by: e.name,
        order_by: [desc: sum(e.event_count)],
        limit: ^limit,
        select: {e.name, sum(e.event_count)}

    query = filter_game(query, game_id)
    rows = Repo.all(query)

    rows =
      if rows == [] do
        fallback_top_events(game_id, since, limit)
      else
        rows
      end

    Enum.map(rows, fn {name, count} -> %{name: name, count: to_int(count)} end)
  end

  def dau_series(game_id \\ nil, days \\ 14) do
    since = DateTime.add(DateTime.utc_now(), -days, :day)

    query =
      from p in "daily_active_players",
        where: p.bucket >= ^since,
        group_by: p.bucket,
        order_by: p.bucket,
        select: {p.bucket, count(p.player_id, :distinct)}

    query = filter_game(query, game_id)
    rows = Repo.all(query)

    rows =
      if rows == [] do
        fallback_dau_series(game_id, since)
      else
        rows
      end

    Enum.map(rows, fn {bucket, count} -> %{bucket: bucket, count: to_int(count)} end)
  end

  def retention(game_id \\ nil) do
    today = Date.utc_today()
    d1 = retention_for(game_id, Date.add(today, -1), 1)
    d7 = retention_for(game_id, Date.add(today, -7), 7)
    %{d1: d1, d7: d7}
  end

  def refresh_aggregates! do
    for view <-
          ~w(events_per_game_hourly events_per_game_daily daily_active_players daily_sessions event_names_daily) do
      Repo.query!("CALL refresh_continuous_aggregate('#{view}', NULL, NULL)")
    end

    :ok
  end

  defp persist_claimed(game, envelope, batch_opt_out, server_now) do
    player_attrs = %{
      install_id: envelope.install_id,
      player_id: envelope.player_id,
      platform: envelope.platform,
      app_version: envelope.app_version,
      device_tier: envelope.device_tier,
      locale: envelope.locale,
      seen_at: envelope.time
    }

    player_attrs =
      if envelope.analytics_opt_out || batch_opt_out do
        Map.put(player_attrs, :analytics_opt_out, true)
      else
        player_attrs
      end

    {:ok, player} = Players.upsert_from_event(game.id, player_attrs)

    opted_out? =
      batch_opt_out or envelope.analytics_opt_out or (player && player.analytics_opt_out)

    if opted_out? do
      {:ok, :opted_out, envelope.event_id}
    else
      player_id = player && player.id

      if envelope.session_id do
        Players.touch_session(game.id, player_id, envelope.session_id, %{
          platform: envelope.platform,
          app_version: envelope.app_version,
          seen_at: envelope.time
        })
      end

      row = %{
        time: envelope.time,
        game_id: dump_uuid(game.id),
        event_id: dump_uuid(envelope.event_id),
        name: envelope.name,
        schema_version: envelope.schema_version,
        player_id: dump_uuid(player_id),
        install_id: envelope.install_id,
        session_id: envelope.session_id,
        client_timestamp: envelope.client_timestamp,
        server_timestamp: server_now,
        app_version: envelope.app_version,
        content_version: envelope.content_version,
        platform: envelope.platform,
        device_tier: envelope.device_tier,
        locale: envelope.locale,
        entitlements: envelope.entitlements,
        payload: envelope.payload
      }

      {1, _} = Repo.insert_all("events", [row])

      event = Map.merge(envelope, %{game_id: game.id, player_id: player_id, game_slug: game.slug})
      broadcast_event(game, event)
      Chronogame.LiveActivity.track(game.id, envelope.session_id, player_id)

      {:ok, :accepted, envelope.event_id}
    end
  end

  defp claim_event_id(game_id, event_id, received_at) do
    sql = """
    INSERT INTO ingested_event_ids (game_id, event_id, received_at)
    VALUES ($1::uuid, $2::uuid, $3)
    ON CONFLICT (game_id, event_id) DO NOTHING
    RETURNING event_id
    """

    case Repo.query(sql, [dump_uuid(game_id), dump_uuid(event_id), received_at]) do
      {:ok, %{num_rows: 1}} -> {:ok, :claimed}
      {:ok, %{num_rows: 0}} -> {:ok, :duplicate}
      {:error, reason} -> {:error, reason}
    end
  end

  defp normalize_event(raw, server_now) when is_map(raw) do
    raw = stringify(raw)
    event_id = raw["event_id"]
    name = raw["name"]
    install_id = raw["install_id"] || raw["player_id"]
    client_ts = parse_datetime(raw["timestamp"] || raw["client_timestamp"])

    cond do
      not valid_uuid?(event_id) ->
        {:error, %{event_id: event_id, reason: "invalid event_id"}}

      not is_binary(name) or String.trim(name) == "" ->
        {:error, %{event_id: event_id, reason: "missing name"}}

      is_nil(install_id) or install_id == "" ->
        {:error, %{event_id: event_id, reason: "missing player_id or install_id"}}

      true ->
        time = choose_time(client_ts, server_now)

        {:ok,
         %{
           event_id: normalize_uuid(event_id),
           name: String.slice(name, 0, 120),
           schema_version: parse_int(raw["schema_version"], 1),
           player_id: blank_to_nil(raw["player_id"]),
           install_id: to_string(install_id),
           session_id: blank_to_nil(raw["session_id"]),
           client_timestamp: client_ts,
           time: time,
           app_version: blank_to_nil(raw["app_version"]),
           content_version: blank_to_nil(raw["content_version"]),
           platform: blank_to_nil(raw["platform"]),
           device_tier: blank_to_nil(raw["device_tier"]),
           locale: blank_to_nil(raw["locale"]),
           entitlements: map_or_empty(raw["entitlements"]),
           payload: map_or_empty(raw["payload"]),
           analytics_opt_out: truthy?(raw["analytics_opt_out"])
         }}
    end
  end

  defp normalize_event(_, _), do: {:error, %{reason: "event must be an object"}}

  defp extract_events(%{"events" => events}) when is_list(events), do: events
  defp extract_events(%{events: events}) when is_list(events), do: events
  defp extract_events(event) when is_map(event), do: [event]

  defp broadcast_event(game, event) do
    Phoenix.PubSub.broadcast(@pubsub, "events:all", {:new_event, event})
    Phoenix.PubSub.broadcast(@pubsub, "events:#{game.id}", {:new_event, event})
    Phoenix.PubSub.broadcast(@pubsub, "dashboard:all", {:metrics_tick, game.id})
    Phoenix.PubSub.broadcast(@pubsub, "dashboard:#{game.id}", {:metrics_tick, game.id})
  end

  defp distinct_players(game_id, start, stop) do
    query =
      from p in "daily_active_players",
        where: p.bucket >= ^start and p.bucket < ^stop,
        select: count(p.player_id, :distinct)

    query = filter_game(query, game_id)

    case Repo.one(query) do
      n when is_integer(n) and n > 0 ->
        n

      _ ->
        q =
          from e in Event,
            where: e.time >= ^start and e.time < ^stop and not is_nil(e.player_id),
            select: count(e.player_id, :distinct)

        q = if game_id, do: from(e in q, where: e.game_id == ^game_id), else: q
        Repo.one(q) || 0
    end
  end

  defp retention_for(game_id, cohort_day, offset_days) do
    cohort_start = DateTime.new!(cohort_day, ~T[00:00:00], "Etc/UTC")
    cohort_stop = DateTime.add(cohort_start, 1, :day)
    retain_start = DateTime.add(cohort_start, offset_days, :day)
    retain_stop = DateTime.add(retain_start, 1, :day)

    cohort_query =
      from p in Chronogame.Players.Player,
        where: p.first_seen_at >= ^cohort_start and p.first_seen_at < ^cohort_stop,
        select: p.id

    cohort_query =
      if game_id, do: from(p in cohort_query, where: p.game_id == ^game_id), else: cohort_query

    cohort_ids = Repo.all(cohort_query)
    cohort_size = length(cohort_ids)

    if cohort_size == 0 do
      %{cohort: 0, retained: 0, rate: 0.0}
    else
      retained_query =
        from e in Event,
          where: e.player_id in ^cohort_ids and e.time >= ^retain_start and e.time < ^retain_stop,
          select: count(e.player_id, :distinct)

      retained = Repo.one(retained_query) || 0

      %{
        cohort: cohort_size,
        retained: retained,
        rate: Float.round(retained / cohort_size * 100, 1)
      }
    end
  end

  defp fallback_hourly(game_id, since) do
    query =
      from e in Event,
        where: e.time >= ^since,
        group_by: fragment("time_bucket('1 hour', ?)", e.time),
        order_by: fragment("time_bucket('1 hour', ?)", e.time),
        select: {fragment("time_bucket('1 hour', ?)", e.time), count(e.event_id)}

    query = if game_id, do: from(e in query, where: e.game_id == ^game_id), else: query
    Enum.map(Repo.all(query), fn {bucket, count} -> %{bucket: bucket, count: count} end)
  end

  defp fallback_daily(game_id, since) do
    query =
      from e in Event,
        where: e.time >= ^since,
        group_by: fragment("time_bucket('1 day', ?)", e.time),
        order_by: fragment("time_bucket('1 day', ?)", e.time),
        select: {fragment("time_bucket('1 day', ?)", e.time), count(e.event_id)}

    query = if game_id, do: from(e in query, where: e.game_id == ^game_id), else: query
    Enum.map(Repo.all(query), fn {bucket, count} -> %{bucket: bucket, count: count} end)
  end

  defp fallback_sessions(game_id, since) do
    query =
      from e in Event,
        where: e.time >= ^since and not is_nil(e.session_id),
        select: count(e.session_id, :distinct)

    query = if game_id, do: from(e in query, where: e.game_id == ^game_id), else: query
    Repo.one(query) || 0
  end

  defp fallback_top_events(game_id, since, limit) do
    query =
      from e in Event,
        where: e.time >= ^since,
        group_by: e.name,
        order_by: [desc: count(e.event_id)],
        limit: ^limit,
        select: {e.name, count(e.event_id)}

    query = if game_id, do: from(e in query, where: e.game_id == ^game_id), else: query
    Repo.all(query)
  end

  defp fallback_dau_series(game_id, since) do
    query =
      from e in Event,
        where: e.time >= ^since and not is_nil(e.player_id),
        group_by: fragment("time_bucket('1 day', ?)", e.time),
        order_by: fragment("time_bucket('1 day', ?)", e.time),
        select: {fragment("time_bucket('1 day', ?)", e.time), count(e.player_id, :distinct)}

    query = if game_id, do: from(e in query, where: e.game_id == ^game_id), else: query
    Repo.all(query)
  end

  defp stringify(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp valid_uuid?(value) when is_binary(value) do
    match?({:ok, _}, Ecto.UUID.cast(value))
  end

  defp valid_uuid?(_), do: false

  defp normalize_uuid(value) do
    {:ok, uuid} = Ecto.UUID.cast(value)
    uuid
  end

  defp parse_datetime(nil), do: nil
  defp parse_datetime(%DateTime{} = dt), do: dt

  defp parse_datetime(value) when is_integer(value) do
    DateTime.from_unix!(value)
  end

  defp parse_datetime(value) when is_float(value) do
    DateTime.from_unix!(trunc(value))
  end

  defp parse_datetime(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _} -> dt
      _ -> nil
    end
  end

  defp parse_datetime(_), do: nil

  defp choose_time(nil, server_now), do: server_now

  defp choose_time(client_ts, server_now) do
    skew = abs(DateTime.diff(server_now, client_ts, :second))
    if skew <= 7 * 24 * 3600, do: client_ts, else: server_now
  end

  defp parse_int(nil, default), do: default
  defp parse_int(value, _default) when is_integer(value), do: value

  defp parse_int(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {n, _} -> n
      :error -> default
    end
  end

  defp parse_int(_, default), do: default

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: to_string(value)

  defp map_or_empty(value) when is_map(value), do: value
  defp map_or_empty(_), do: %{}

  defp truthy?(value) when value in [true, "true", "1", 1], do: true
  defp truthy?(_), do: false

  defp dump_uuid(nil), do: nil

  defp dump_uuid(value) do
    {:ok, dumped} = Ecto.UUID.dump(value)
    dumped
  end

  defp filter_game(query, nil), do: query

  defp filter_game(query, game_id) do
    from(row in query, where: row.game_id == type(^game_id, Ecto.UUID))
  end

  defp to_int(nil), do: 0
  defp to_int(%Decimal{} = value), do: Decimal.to_integer(value)
  defp to_int(value) when is_integer(value), do: value
  defp to_int(value) when is_float(value), do: trunc(value)
  defp to_int(_), do: 0
end
