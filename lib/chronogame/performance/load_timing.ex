defmodule Chronogame.Performance.LoadTiming do
  use Ecto.Schema

  @primary_key false
  @foreign_key_type :binary_id

  schema "load_timings" do
    field :time, :utc_datetime_usec
    field :timing_id, Ecto.UUID
    field :install_id, :string
    field :session_id, :string
    field :kind, :string
    field :duration_ms, :integer
    field :map_id, :string
    field :asset_id, :string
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
