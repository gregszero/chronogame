defmodule Chronogame.Players.Player do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "players" do
    field :install_id, :string
    field :external_player_id, :string
    field :platform, :string
    field :app_version, :string
    field :content_version, :string
    field :device_tier, :string
    field :device_model, :string
    field :device_type, :string
    field :os_name, :string
    field :os_version, :string
    field :locale, :string
    field :analytics_opt_out, :boolean, default: false
    field :first_seen_at, :utc_datetime_usec
    field :last_seen_at, :utc_datetime_usec
    field :anonymized_at, :utc_datetime

    belongs_to :game, Chronogame.Games.Game
    has_many :sessions, Chronogame.Players.Session

    timestamps(type: :utc_datetime)
  end

  def changeset(player, attrs) do
    player
    |> cast(attrs, [
      :game_id,
      :install_id,
      :external_player_id,
      :platform,
      :app_version,
      :content_version,
      :device_tier,
      :device_model,
      :device_type,
      :os_name,
      :os_version,
      :locale,
      :analytics_opt_out,
      :first_seen_at,
      :last_seen_at,
      :anonymized_at
    ])
    |> validate_required([:game_id, :install_id, :first_seen_at, :last_seen_at])
    |> unique_constraint([:game_id, :install_id])
  end
end
