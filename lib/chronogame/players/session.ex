defmodule Chronogame.Players.Session do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "player_sessions" do
    field :session_id, :string
    field :platform, :string
    field :app_version, :string
    field :started_at, :utc_datetime_usec
    field :last_event_at, :utc_datetime_usec
    field :event_count, :integer, default: 0

    belongs_to :game, Chronogame.Games.Game
    belongs_to :player, Chronogame.Players.Player

    timestamps(type: :utc_datetime)
  end

  def changeset(session, attrs) do
    session
    |> cast(attrs, [
      :game_id,
      :player_id,
      :session_id,
      :platform,
      :app_version,
      :started_at,
      :last_event_at,
      :event_count
    ])
    |> validate_required([:game_id, :session_id, :started_at, :last_event_at])
    |> unique_constraint([:game_id, :session_id])
  end
end
