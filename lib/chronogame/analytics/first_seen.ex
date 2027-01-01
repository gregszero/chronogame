defmodule Chronogame.Analytics.FirstSeen do
  @moduledoc """
  Incremental install / first-seen tracking per player per game.

  Install time is the earliest `first_open` or `session_start` when either
  event exists; otherwise it is the first stored event. Daily activity is
  recorded alongside so cohort retention does not scan the raw hypertable.
  """

  alias Chronogame.Repo

  @install_events ~w(first_open session_start)

  def install_event?(name) when is_binary(name), do: name in @install_events
  def install_event?(_), do: false

  def country_from(locale, payload \\ %{}) do
    payload_country =
      cond do
        is_map(payload) -> payload["country"] || payload[:country]
        true -> nil
      end

    cond do
      is_binary(payload_country) and String.trim(payload_country) != "" ->
        payload_country |> String.trim() |> String.upcase()

      is_binary(locale) ->
        case Regex.run(~r/[-_]([A-Za-z]{2,3})$/, locale) do
          [_, region] -> String.upcase(region)
          _ -> nil
        end

      true ->
        nil
    end
  end

  def record_event(game_id, player_id, event) when is_binary(game_id) and is_binary(player_id) do
    time = event[:time] || event["time"]
    name = event[:name] || event["name"]
    platform = blank_to_nil(event[:platform] || event["platform"])
    app_version = blank_to_nil(event[:app_version] || event["app_version"])
    locale = blank_to_nil(event[:locale] || event["locale"])
    payload = event[:payload] || event["payload"] || %{}
    country = country_from(locale, payload)
    day = utc_date(time)

    Repo.transaction(fn ->
      upsert_first_seen(game_id, player_id, %{
        time: time,
        name: name,
        platform: platform,
        app_version: app_version,
        locale: locale,
        country: country
      })

      record_activity(game_id, player_id, day)
      sync_player_first_seen_at(game_id, player_id)
    end)

    :ok
  end

  def record_event(_game_id, _player_id, _event), do: :ok

  def record_activity(game_id, player_id, %Date{} = day)
      when is_binary(game_id) and is_binary(player_id) do
    Repo.query!(
      """
      INSERT INTO player_daily_activity (game_id, player_id, day)
      VALUES ($1::uuid, $2::uuid, $3)
      ON CONFLICT (game_id, player_id, day) DO NOTHING
      """,
      [dump_uuid(game_id), dump_uuid(player_id), day]
    )

    :ok
  end

  def record_activity(_, _, _), do: :ok

  def delete_player(game_id, player_id) do
    Repo.query!(
      "DELETE FROM player_daily_activity WHERE game_id = $1::uuid AND player_id = $2::uuid",
      [dump_uuid(game_id), dump_uuid(player_id)]
    )

    Repo.query!(
      "DELETE FROM player_first_seen WHERE game_id = $1::uuid AND player_id = $2::uuid",
      [dump_uuid(game_id), dump_uuid(player_id)]
    )

    :ok
  end

  def backfill! do
    Repo.query!("DELETE FROM player_daily_activity")
    Repo.query!("DELETE FROM player_first_seen")

    Repo.query!("""
    INSERT INTO player_first_seen (
      game_id, player_id, first_event_at, first_event_name,
      install_event_at, install_event_name, first_seen_at, first_seen_on,
      source, platform, app_version, locale, country, inserted_at, updated_at
    )
    SELECT
      d.game_id,
      d.player_id,
      d.first_event_at,
      d.first_event_name,
      d.install_event_at,
      d.install_event_name,
      COALESCE(d.install_event_at, d.first_event_at),
      (COALESCE(d.install_event_at, d.first_event_at) AT TIME ZONE 'UTC')::date,
      CASE WHEN d.install_event_name IS NOT NULL THEN d.install_event_name ELSE 'first_event' END,
      d.platform,
      d.app_version,
      d.locale,
      CASE
        WHEN NULLIF(d.payload ->> 'country', '') IS NOT NULL THEN UPPER(d.payload ->> 'country')
        WHEN d.locale ~ '[-_][A-Za-z]{2,3}$' THEN UPPER(SUBSTRING(d.locale FROM '[-_]([A-Za-z]{2,3})$'))
        ELSE NULL
      END,
      NOW(),
      NOW()
    FROM (
      SELECT DISTINCT ON (e.game_id, e.player_id)
        e.game_id,
        e.player_id,
        stats.first_event_at,
        stats.first_event_name,
        stats.install_event_at,
        stats.install_event_name,
        e.platform,
        e.app_version,
        e.locale,
        e.payload
      FROM events e
      INNER JOIN (
        SELECT
          game_id,
          player_id,
          MIN(time) AS first_event_at,
          (ARRAY_AGG(name ORDER BY time ASC, name ASC))[1] AS first_event_name,
          MIN(time) FILTER (WHERE name IN ('first_open', 'session_start')) AS install_event_at,
          (ARRAY_AGG(name ORDER BY time ASC, name ASC)
            FILTER (WHERE name IN ('first_open', 'session_start')))[1] AS install_event_name
        FROM events
        WHERE player_id IS NOT NULL
        GROUP BY game_id, player_id
      ) stats ON stats.game_id = e.game_id AND stats.player_id = e.player_id
      WHERE e.player_id IS NOT NULL
        AND e.time = COALESCE(stats.install_event_at, stats.first_event_at)
      ORDER BY
        e.game_id,
        e.player_id,
        CASE WHEN e.name IN ('first_open', 'session_start') THEN 0 ELSE 1 END,
        e.time ASC
    ) d
    """)

    Repo.query!("""
    INSERT INTO player_first_seen (
      game_id, player_id, first_event_at, first_event_name,
      install_event_at, install_event_name, first_seen_at, first_seen_on,
      source, platform, app_version, locale, country, inserted_at, updated_at
    )
    SELECT
      p.game_id, p.id, p.first_seen_at, NULL, NULL, NULL, p.first_seen_at,
      (p.first_seen_at AT TIME ZONE 'UTC')::date, 'first_event',
      p.platform, p.app_version, p.locale,
      CASE
        WHEN p.locale ~ '[-_][A-Za-z]{2,3}$' THEN UPPER(SUBSTRING(p.locale FROM '[-_]([A-Za-z]{2,3})$'))
        ELSE NULL
      END,
      NOW(), NOW()
    FROM players p
    WHERE NOT EXISTS (
      SELECT 1 FROM player_first_seen fs
      WHERE fs.game_id = p.game_id AND fs.player_id = p.id
    )
    """)

    Repo.query!("""
    UPDATE players p
    SET first_seen_at = fs.first_seen_at
    FROM player_first_seen fs
    WHERE fs.player_id = p.id AND fs.game_id = p.game_id
    """)

    Repo.query!("""
    INSERT INTO player_daily_activity (game_id, player_id, day)
    SELECT DISTINCT game_id, player_id, (time AT TIME ZONE 'UTC')::date
    FROM events
    WHERE player_id IS NOT NULL
    ON CONFLICT DO NOTHING
    """)

    :ok
  end

  defp upsert_first_seen(game_id, player_id, event) do
    existing = lock_row(game_id, player_id)
    next = merge_first_seen(existing, event)

    Repo.query!(
      """
      INSERT INTO player_first_seen (
        game_id, player_id, first_event_at, first_event_name,
        install_event_at, install_event_name, first_seen_at, first_seen_on,
        source, platform, app_version, locale, country, inserted_at, updated_at
      ) VALUES (
        $1::uuid, $2::uuid, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, NOW(), NOW()
      )
      ON CONFLICT (game_id, player_id) DO UPDATE SET
        first_event_at = EXCLUDED.first_event_at,
        first_event_name = EXCLUDED.first_event_name,
        install_event_at = EXCLUDED.install_event_at,
        install_event_name = EXCLUDED.install_event_name,
        first_seen_at = EXCLUDED.first_seen_at,
        first_seen_on = EXCLUDED.first_seen_on,
        source = EXCLUDED.source,
        platform = EXCLUDED.platform,
        app_version = EXCLUDED.app_version,
        locale = EXCLUDED.locale,
        country = EXCLUDED.country,
        updated_at = NOW()
      """,
      [
        dump_uuid(game_id),
        dump_uuid(player_id),
        next.first_event_at,
        next.first_event_name,
        next.install_event_at,
        next.install_event_name,
        next.first_seen_at,
        next.first_seen_on,
        next.source,
        next.platform,
        next.app_version,
        next.locale,
        next.country
      ]
    )
  end

  defp lock_row(game_id, player_id) do
    %{rows: rows, columns: columns} =
      Repo.query!(
        """
        SELECT first_event_at, first_event_name, install_event_at, install_event_name,
               first_seen_at, first_seen_on, source, platform, app_version, locale, country
        FROM player_first_seen
        WHERE game_id = $1::uuid AND player_id = $2::uuid
        FOR UPDATE
        """,
        [dump_uuid(game_id), dump_uuid(player_id)]
      )

    case rows do
      [row] ->
        columns
        |> Enum.zip(row)
        |> Map.new(fn {k, v} -> {String.to_atom(k), v} end)

      [] ->
        nil
    end
  end

  defp merge_first_seen(nil, event) do
    install? = install_event?(event.name)

    %{
      first_event_at: event.time,
      first_event_name: event.name,
      install_event_at: if(install?, do: event.time, else: nil),
      install_event_name: if(install?, do: event.name, else: nil),
      first_seen_at: event.time,
      first_seen_on: utc_date(event.time),
      source: if(install?, do: event.name, else: "first_event"),
      platform: event.platform,
      app_version: event.app_version,
      locale: event.locale,
      country: event.country
    }
  end

  defp merge_first_seen(existing, event) do
    first_event? = earlier?(event.time, existing.first_event_at)

    {first_event_at, first_event_name} =
      if first_event? do
        {event.time, event.name}
      else
        {existing.first_event_at, existing.first_event_name}
      end

    {install_event_at, install_event_name, install_dims} =
      cond do
        install_event?(event.name) and
            (is_nil(existing.install_event_at) or earlier?(event.time, existing.install_event_at)) ->
          {event.time, event.name, event}

        true ->
          {existing.install_event_at, existing.install_event_name, nil}
      end

    first_seen_at = install_event_at || first_event_at

    dims =
      cond do
        install_dims ->
          install_dims

        is_nil(install_event_at) and first_event? ->
          event

        true ->
          existing
      end

    %{
      first_event_at: first_event_at,
      first_event_name: first_event_name,
      install_event_at: install_event_at,
      install_event_name: install_event_name,
      first_seen_at: first_seen_at,
      first_seen_on: utc_date(first_seen_at),
      source: install_event_name || "first_event",
      platform: dims.platform,
      app_version: dims.app_version,
      locale: dims.locale,
      country: dims.country
    }
  end

  defp sync_player_first_seen_at(game_id, player_id) do
    Repo.query!(
      """
      UPDATE players p
      SET first_seen_at = fs.first_seen_at
      FROM player_first_seen fs
      WHERE p.id = $2::uuid
        AND p.game_id = $1::uuid
        AND fs.player_id = p.id
        AND fs.game_id = p.game_id
        AND p.first_seen_at IS DISTINCT FROM fs.first_seen_at
      """,
      [dump_uuid(game_id), dump_uuid(player_id)]
    )
  end

  defp earlier?(%DateTime{} = a, %DateTime{} = b), do: DateTime.compare(a, b) == :lt

  defp earlier?(%NaiveDateTime{} = a, %NaiveDateTime{} = b),
    do: NaiveDateTime.compare(a, b) == :lt

  defp earlier?(a, b) do
    earlier?(to_datetime(a), to_datetime(b))
  end

  defp utc_date(%Date{} = date), do: date
  defp utc_date(%DateTime{} = dt), do: DateTime.to_date(dt)
  defp utc_date(%NaiveDateTime{} = dt), do: NaiveDateTime.to_date(dt)

  defp to_datetime(%DateTime{} = dt), do: dt
  defp to_datetime(%NaiveDateTime{} = dt), do: DateTime.from_naive!(dt, "Etc/UTC")

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp dump_uuid(value) do
    {:ok, dumped} = Ecto.UUID.dump(value)
    dumped
  end
end
