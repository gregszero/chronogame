defmodule Chronogame.Repo.Migrations.AddPlayerDeviceAttributes do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    alter table(:players) do
      add :content_version, :string
      add :device_model, :string
      add :device_type, :string
      add :os_name, :string
      add :os_version, :string
    end

    alter table(:events) do
      add :device_model, :string
      add :device_type, :string
      add :os_name, :string
      add :os_version, :string
    end

    create index(:players, [:game_id, :platform])
    create index(:players, [:game_id, :app_version])
    create index(:players, [:game_id, :device_tier])
    create index(:players, [:game_id, :os_version])
    create index(:players, [:game_id, :device_model])

    execute("""
    CREATE INDEX players_active_game_idx
    ON players (game_id, last_seen_at DESC)
    WHERE analytics_opt_out = FALSE AND anonymized_at IS NULL
    """)

    execute("""
    UPDATE players AS p
    SET content_version = latest.content_version
    FROM (
      SELECT DISTINCT ON (player_id)
        player_id,
        content_version
      FROM events
      WHERE player_id IS NOT NULL
        AND content_version IS NOT NULL
        AND content_version <> ''
      ORDER BY player_id, time DESC
    ) AS latest
    WHERE p.id = latest.player_id
      AND p.content_version IS NULL
    """)

    execute("""
    CREATE MATERIALIZED VIEW daily_player_app_versions
    WITH (timescaledb.continuous) AS
    SELECT
      time_bucket(INTERVAL '1 day', time) AS bucket,
      game_id,
      player_id,
      app_version
    FROM events
    WHERE player_id IS NOT NULL
    GROUP BY bucket, game_id, player_id, app_version
    WITH NO DATA
    """)

    execute("""
    SELECT add_continuous_aggregate_policy('daily_player_app_versions',
      start_offset => INTERVAL '14 days',
      end_offset => INTERVAL '1 minute',
      schedule_interval => INTERVAL '1 minute')
    """)
  end

  def down do
    execute("DROP MATERIALIZED VIEW IF EXISTS daily_player_app_versions CASCADE")
    execute("DROP INDEX IF EXISTS players_active_game_idx")

    drop_if_exists index(:players, [:game_id, :device_model])
    drop_if_exists index(:players, [:game_id, :os_version])
    drop_if_exists index(:players, [:game_id, :device_tier])
    drop_if_exists index(:players, [:game_id, :app_version])
    drop_if_exists index(:players, [:game_id, :platform])

    alter table(:events) do
      remove :os_version
      remove :os_name
      remove :device_type
      remove :device_model
    end

    alter table(:players) do
      remove :os_version
      remove :os_name
      remove :device_type
      remove :device_model
      remove :content_version
    end
  end
end
