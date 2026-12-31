defmodule Chronogame.Repo.Migrations.CreateEventsHypertable do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    execute("CREATE EXTENSION IF NOT EXISTS timescaledb")

    create table(:events, primary_key: false) do
      add :time, :utc_datetime_usec, null: false
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :event_id, :uuid, null: false
      add :name, :string, null: false
      add :schema_version, :integer, null: false, default: 1
      add :player_id, references(:players, type: :binary_id, on_delete: :nilify_all)
      add :install_id, :string
      add :session_id, :string
      add :client_timestamp, :utc_datetime_usec
      add :server_timestamp, :utc_datetime_usec, null: false
      add :app_version, :string
      add :content_version, :string
      add :platform, :string
      add :device_tier, :string
      add :locale, :string
      add :entitlements, :map, null: false, default: %{}
      add :payload, :map, null: false, default: %{}
    end

    execute("""
    SELECT create_hypertable(
      'events',
      by_range('time', INTERVAL '1 day'),
      if_not_exists => TRUE
    )
    """)

    create index(:events, [:game_id, :time])
    create index(:events, [:game_id, :name, :time])
    create index(:events, [:game_id, :player_id, :time])
    create index(:events, [:game_id, :session_id, :time])
    create index(:events, [:event_id])

    execute("""
    ALTER TABLE events SET (
      timescaledb.compress,
      timescaledb.compress_segmentby = 'game_id',
      timescaledb.compress_orderby = 'time DESC'
    )
    """)

    execute("SELECT add_compression_policy('events', INTERVAL '1 month')")

    execute("""
    CREATE MATERIALIZED VIEW events_per_game_hourly
    WITH (timescaledb.continuous) AS
    SELECT
      time_bucket(INTERVAL '1 hour', time) AS bucket,
      game_id,
      COUNT(*)::bigint AS event_count
    FROM events
    GROUP BY bucket, game_id
    WITH NO DATA
    """)

    execute("""
    CREATE MATERIALIZED VIEW events_per_game_daily
    WITH (timescaledb.continuous) AS
    SELECT
      time_bucket(INTERVAL '1 day', time) AS bucket,
      game_id,
      COUNT(*)::bigint AS event_count
    FROM events
    GROUP BY bucket, game_id
    WITH NO DATA
    """)

    execute("""
    CREATE MATERIALIZED VIEW daily_active_players
    WITH (timescaledb.continuous) AS
    SELECT
      time_bucket(INTERVAL '1 day', time) AS bucket,
      game_id,
      player_id
    FROM events
    WHERE player_id IS NOT NULL
    GROUP BY bucket, game_id, player_id
    WITH NO DATA
    """)

    execute("""
    CREATE MATERIALIZED VIEW daily_sessions
    WITH (timescaledb.continuous) AS
    SELECT
      time_bucket(INTERVAL '1 day', time) AS bucket,
      game_id,
      session_id
    FROM events
    WHERE session_id IS NOT NULL
    GROUP BY bucket, game_id, session_id
    WITH NO DATA
    """)

    execute("""
    CREATE MATERIALIZED VIEW event_names_daily
    WITH (timescaledb.continuous) AS
    SELECT
      time_bucket(INTERVAL '1 day', time) AS bucket,
      game_id,
      name,
      COUNT(*)::bigint AS event_count
    FROM events
    GROUP BY bucket, game_id, name
    WITH NO DATA
    """)

    for view <-
          ~w(events_per_game_hourly events_per_game_daily daily_active_players daily_sessions event_names_daily) do
      execute("""
      SELECT add_continuous_aggregate_policy('#{view}',
        start_offset => INTERVAL '7 days',
        end_offset => INTERVAL '1 minute',
        schedule_interval => INTERVAL '1 minute')
      """)
    end
  end

  def down do
    execute("DROP MATERIALIZED VIEW IF EXISTS event_names_daily CASCADE")
    execute("DROP MATERIALIZED VIEW IF EXISTS daily_sessions CASCADE")
    execute("DROP MATERIALIZED VIEW IF EXISTS daily_active_players CASCADE")
    execute("DROP MATERIALIZED VIEW IF EXISTS events_per_game_daily CASCADE")
    execute("DROP MATERIALIZED VIEW IF EXISTS events_per_game_hourly CASCADE")
    drop table(:events)
  end
end
