defmodule Chronogame.Performance.Sample do
  use Ecto.Schema

  @primary_key false
  @foreign_key_type :binary_id

  schema "perf_samples" do
    field :time, :utc_datetime_usec
    field :sample_id, Ecto.UUID
    field :install_id, :string
    field :session_id, :string
    field :map_id, :string
    field :window_ms, :integer
    field :fps_avg, :float
    field :fps_p5, :float
    field :fps_p1, :float
    field :frame_ms_p95, :float
    field :frame_ms_p99, :float
    field :jank_count, :integer
    field :mem_static_avg_mb, :float
    field :mem_static_peak_mb, :float
    field :mem_video_avg_mb, :float
    field :mem_video_peak_mb, :float
    field :draw_calls_avg, :float
    field :draw_calls_peak, :integer
    field :object_count_avg, :float
    field :object_count_peak, :integer
    field :battery_pct, :float
    field :battery_state, :string
    field :thermal_state, :string
    field :device_model, :string
    field :os_name, :string
    field :os_version, :string
    field :device_tier, :string
    field :platform, :string
    field :app_version, :string
    field :content_version, :string
    field :renderer, :string
    field :resolution, :string
    field :server_timestamp, :utc_datetime_usec

    belongs_to :game, Chronogame.Games.Game
    belongs_to :player, Chronogame.Players.Player
  end
end
