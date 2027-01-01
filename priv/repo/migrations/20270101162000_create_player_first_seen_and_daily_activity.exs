defmodule Chronogame.Repo.Migrations.CreatePlayerFirstSeenAndDailyActivity do
  use Ecto.Migration

  def up do
    create table(:player_first_seen, primary_key: false) do
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :player_id, references(:players, type: :binary_id, on_delete: :delete_all), null: false
      add :first_event_at, :utc_datetime_usec, null: false
      add :first_event_name, :string
      add :install_event_at, :utc_datetime_usec
      add :install_event_name, :string
      add :first_seen_at, :utc_datetime_usec, null: false
      add :first_seen_on, :date, null: false
      add :source, :string, null: false
      add :platform, :string
      add :app_version, :string
      add :locale, :string
      add :country, :string

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:player_first_seen, [:game_id, :player_id])
    create index(:player_first_seen, [:game_id, :first_seen_on])
    create index(:player_first_seen, [:game_id, :platform])
    create index(:player_first_seen, [:game_id, :app_version])
    create index(:player_first_seen, [:game_id, :country])

    create table(:player_daily_activity, primary_key: false) do
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :player_id, references(:players, type: :binary_id, on_delete: :delete_all), null: false
      add :day, :date, null: false
    end

    create unique_index(:player_daily_activity, [:game_id, :player_id, :day])
    create index(:player_daily_activity, [:game_id, :day])

    execute(backfill_first_seen_sql())
    execute(backfill_players_without_events_sql())
    execute(sync_player_first_seen_at_sql())
    execute(backfill_daily_activity_sql())
  end

  def down do
    drop table(:player_daily_activity)
    drop table(:player_first_seen)
  end

  defp backfill_first_seen_sql do
    """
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
      COALESCE(d.install_event_at, d.first_event_at) AS first_seen_at,
      (COALESCE(d.install_event_at, d.first_event_at) AT TIME ZONE 'UTC')::date AS first_seen_on,
      CASE
        WHEN d.install_event_name IS NOT NULL THEN d.install_event_name
        ELSE 'first_event'
      END AS source,
      d.platform,
      d.app_version,
      d.locale,
      #{country_sql("d.locale", "d.payload")} AS country,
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
      ) stats
        ON stats.game_id = e.game_id AND stats.player_id = e.player_id
      WHERE e.player_id IS NOT NULL
        AND e.time = COALESCE(stats.install_event_at, stats.first_event_at)
      ORDER BY
        e.game_id,
        e.player_id,
        CASE WHEN e.name IN ('first_open', 'session_start') THEN 0 ELSE 1 END,
        e.time ASC
    ) d
    ON CONFLICT (game_id, player_id) DO NOTHING
    """
  end

  defp backfill_players_without_events_sql do
    """
    INSERT INTO player_first_seen (
      game_id, player_id, first_event_at, first_event_name,
      install_event_at, install_event_name, first_seen_at, first_seen_on,
      source, platform, app_version, locale, country, inserted_at, updated_at
    )
    SELECT
      p.game_id,
      p.id,
      p.first_seen_at,
      NULL,
      NULL,
      NULL,
      p.first_seen_at,
      (p.first_seen_at AT TIME ZONE 'UTC')::date,
      'first_event',
      p.platform,
      p.app_version,
      p.locale,
      #{country_sql("p.locale", "NULL")} AS country,
      NOW(),
      NOW()
    FROM players p
    WHERE NOT EXISTS (
      SELECT 1 FROM player_first_seen fs
      WHERE fs.game_id = p.game_id AND fs.player_id = p.id
    )
    ON CONFLICT (game_id, player_id) DO NOTHING
    """
  end

  defp sync_player_first_seen_at_sql do
    """
    UPDATE players p
    SET first_seen_at = fs.first_seen_at
    FROM player_first_seen fs
    WHERE fs.player_id = p.id
      AND fs.game_id = p.game_id
      AND p.first_seen_at IS DISTINCT FROM fs.first_seen_at
    """
  end

  defp backfill_daily_activity_sql do
    """
    INSERT INTO player_daily_activity (game_id, player_id, day)
    SELECT DISTINCT
      e.game_id,
      e.player_id,
      (e.time AT TIME ZONE 'UTC')::date
    FROM events e
    WHERE e.player_id IS NOT NULL
    ON CONFLICT (game_id, player_id, day) DO NOTHING
    """
  end

  defp country_sql(locale_expr, payload_expr) do
    payload_country =
      if payload_expr == "NULL" do
        "NULL"
      else
        "NULLIF(#{payload_expr} ->> 'country', '')"
      end

    """
    CASE
      WHEN #{payload_country} IS NOT NULL THEN UPPER(#{payload_country})
      WHEN #{locale_expr} ~ '[-_][A-Za-z]{2,3}$' THEN UPPER(SUBSTRING(#{locale_expr} FROM '[-_]([A-Za-z]{2,3})$'))
      ELSE NULL
    END
    """
  end
end
