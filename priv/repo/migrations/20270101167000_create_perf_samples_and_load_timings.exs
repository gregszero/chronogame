defmodule Chronogame.Repo.Migrations.CreatePerfSamplesAndLoadTimings do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    execute("CREATE EXTENSION IF NOT EXISTS timescaledb")

    create table(:ingested_perf_ids, primary_key: false) do
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :sample_id, :uuid, null: false
      add :kind, :string, null: false
      add :received_at, :utc_datetime_usec, null: false
    end

    create unique_index(:ingested_perf_ids, [:game_id, :sample_id])
    create index(:ingested_perf_ids, [:received_at])

    create table(:perf_samples, primary_key: false) do
      add :time, :utc_datetime_usec, null: false
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :sample_id, :uuid, null: false
      add :player_id, references(:players, type: :binary_id, on_delete: :nilify_all)
      add :install_id, :string
      add :session_id, :string
      add :map_id, :string
      add :window_ms, :integer, null: false
      add :fps_avg, :float, null: false
      add :fps_p5, :float, null: false
      add :fps_p1, :float, null: false
      add :frame_ms_p95, :float, null: false
      add :frame_ms_p99, :float, null: false
      add :jank_count, :integer, null: false, default: 0
      add :mem_static_avg_mb, :float
      add :mem_static_peak_mb, :float
      add :mem_video_avg_mb, :float
      add :mem_video_peak_mb, :float
      add :draw_calls_avg, :float
      add :draw_calls_peak, :integer
      add :object_count_avg, :float
      add :object_count_peak, :integer
      add :battery_pct, :float
      add :battery_state, :string
      add :thermal_state, :string
      add :device_model, :string
      add :os_name, :string
      add :os_version, :string
      add :device_tier, :string
      add :platform, :string
      add :app_version, :string
      add :content_version, :string
      add :renderer, :string
      add :resolution, :string
      add :server_timestamp, :utc_datetime_usec, null: false
    end

    execute("""
    SELECT create_hypertable(
      'perf_samples',
      by_range('time', INTERVAL '1 day'),
      if_not_exists => TRUE
    )
    """)

    create index(:perf_samples, [:game_id, :time])
    create index(:perf_samples, [:game_id, :map_id, :time])
    create index(:perf_samples, [:game_id, :app_version, :time])
    create index(:perf_samples, [:game_id, :device_tier, :time])
    create index(:perf_samples, [:game_id, :player_id, :time])
    create index(:perf_samples, [:sample_id])

    execute("""
    ALTER TABLE perf_samples SET (
      timescaledb.compress,
      timescaledb.compress_segmentby = 'game_id',
      timescaledb.compress_orderby = 'time DESC'
    )
    """)

    execute("SELECT add_compression_policy('perf_samples', INTERVAL '1 month')")

    create table(:load_timings, primary_key: false) do
      add :time, :utc_datetime_usec, null: false
      add :game_id, references(:games, type: :binary_id, on_delete: :delete_all), null: false
      add :timing_id, :uuid, null: false
      add :player_id, references(:players, type: :binary_id, on_delete: :nilify_all)
      add :install_id, :string
      add :session_id, :string
      add :kind, :string, null: false
      add :duration_ms, :integer, null: false
      add :map_id, :string
      add :asset_id, :string
      add :device_model, :string
      add :os_name, :string
      add :os_version, :string
      add :device_tier, :string
      add :platform, :string
      add :app_version, :string
      add :content_version, :string
      add :renderer, :string
      add :resolution, :string
      add :server_timestamp, :utc_datetime_usec, null: false
    end

    execute("""
    SELECT create_hypertable(
      'load_timings',
      by_range('time', INTERVAL '1 day'),
      if_not_exists => TRUE
    )
    """)

    create index(:load_timings, [:game_id, :time])
    create index(:load_timings, [:game_id, :kind, :time])
    create index(:load_timings, [:game_id, :map_id, :time])
    create index(:load_timings, [:game_id, :app_version, :time])
    create index(:load_timings, [:game_id, :player_id, :time])
    create index(:load_timings, [:timing_id])

    execute("""
    ALTER TABLE load_timings SET (
      timescaledb.compress,
      timescaledb.compress_segmentby = 'game_id',
      timescaledb.compress_orderby = 'time DESC'
    )
    """)

    execute("SELECT add_compression_policy('load_timings', INTERVAL '1 month')")

    execute("""
    CREATE MATERIALIZED VIEW perf_samples_hourly
    WITH (timescaledb.continuous) AS
    SELECT
      time_bucket(INTERVAL '1 hour', time) AS bucket,
      game_id,
      map_id,
      device_tier,
      device_model,
      os_name,
      os_version,
      app_version,
      COUNT(*)::bigint AS sample_count,
      SUM(fps_avg) AS fps_avg_sum,
      MIN(fps_p1) AS fps_p1_min,
      SUM(jank_count)::bigint AS jank_sum,
      MAX(mem_static_peak_mb) AS mem_static_peak_mb,
      MAX(mem_video_peak_mb) AS mem_video_peak_mb,
      SUM(draw_calls_avg) AS draw_calls_sum,
      SUM(object_count_avg) AS object_count_sum
    FROM perf_samples
    GROUP BY bucket, game_id, map_id, device_tier, device_model, os_name, os_version, app_version
    WITH NO DATA
    """)

    execute("""
    CREATE MATERIALIZED VIEW load_timings_hourly
    WITH (timescaledb.continuous) AS
    SELECT
      time_bucket(INTERVAL '1 hour', time) AS bucket,
      game_id,
      kind,
      map_id,
      device_tier,
      os_version,
      app_version,
      COUNT(*)::bigint AS timing_count,
      SUM(duration_ms)::bigint AS duration_ms_sum,
      MAX(duration_ms)::integer AS duration_ms_max
    FROM load_timings
    GROUP BY bucket, game_id, kind, map_id, device_tier, os_version, app_version
    WITH NO DATA
    """)

    for view <- ~w(perf_samples_hourly load_timings_hourly) do
      execute("""
      SELECT add_continuous_aggregate_policy('#{view}',
        start_offset => INTERVAL '7 days',
        end_offset => INTERVAL '1 minute',
        schedule_interval => INTERVAL '1 minute')
      """)
    end
  end

  def down do
    execute("DROP MATERIALIZED VIEW IF EXISTS load_timings_hourly CASCADE")
    execute("DROP MATERIALIZED VIEW IF EXISTS perf_samples_hourly CASCADE")
    drop table(:load_timings)
    drop table(:perf_samples)
    drop table(:ingested_perf_ids)
  end
end
