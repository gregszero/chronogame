defmodule Chronogame.Analytics.Event do
  use Ecto.Schema

  @primary_key false
  @foreign_key_type :binary_id

  schema "events" do
    field :time, :utc_datetime_usec
    field :event_id, Ecto.UUID
    field :name, :string
    field :schema_version, :integer
    field :install_id, :string
    field :session_id, :string
    field :client_timestamp, :utc_datetime_usec
    field :server_timestamp, :utc_datetime_usec
    field :app_version, :string
    field :content_version, :string
    field :platform, :string
    field :device_tier, :string
    field :device_model, :string
    field :device_type, :string
    field :os_name, :string
    field :os_version, :string
    field :locale, :string
    field :entitlements, :map
    field :payload, :map
    field :schema_flag, :string

    belongs_to :game, Chronogame.Games.Game
    belongs_to :player, Chronogame.Players.Player
  end
end
