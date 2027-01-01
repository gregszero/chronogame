defmodule Chronogame.Repo.Migrations.CreateHeatmapPoints do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    execute("CREATE EXTENSION IF NOT EXISTS timescaledb")

    create table(:heatmap_points, primary_key: false) do
      add :time, :utc_datetime_usec, null: false
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :player_id, references(:players, type: :binary_id, on_delete: :nilify_all)
      add :install_id, :string
      add :session_id, :string
      add :map, :string, null: false
      add :map_version, :string
      add :platform, :string
      add :kind, :string, null: false
      add :x, :float, null: false
      add :y, :float, null: false
      add :weight, :float, null: false, default: 1.0
      add :obj, :string
      add :source, :string, null: false, default: "replay"
    end

    execute("""
    SELECT create_hypertable(
      'heatmap_points',
      by_range('time', INTERVAL '1 day'),
      if_not_exists => TRUE
    )
    """)

    create index(:heatmap_points, [:game_id, :map, :time])
    create index(:heatmap_points, [:game_id, :map, :kind, :time])
    create index(:heatmap_points, [:game_id, :player_id, :time])
    create index(:heatmap_points, [:game_id, :session_id, :time])

    create table(:map_object_positions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :map, :string, null: false
      add :obj, :string, null: false
      add :x, :float, null: false
      add :y, :float, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:map_object_positions, [:game_id, :map, :obj])

    execute("""
    CREATE MATERIALIZED VIEW heatmap_points_daily
    WITH (timescaledb.continuous) AS
    SELECT
      time_bucket(INTERVAL '1 day', time) AS bucket,
      game_id,
      map,
      map_version,
      platform,
      kind,
      player_id,
      floor(x * 4)::integer AS qx,
      floor(y * 4)::integer AS qy,
      SUM(weight)::double precision AS weight,
      COUNT(*)::bigint AS point_count
    FROM heatmap_points
    GROUP BY bucket, game_id, map, map_version, platform, kind, player_id, qx, qy
    WITH NO DATA
    """)

    execute("""
    SELECT add_continuous_aggregate_policy('heatmap_points_daily',
      start_offset => INTERVAL '14 days',
      end_offset => INTERVAL '1 minute',
      schedule_interval => INTERVAL '1 minute')
    """)
  end

  def down do
    execute("DROP MATERIALIZED VIEW IF EXISTS heatmap_points_daily CASCADE")
    drop table(:map_object_positions)
    drop table(:heatmap_points)
  end
end
