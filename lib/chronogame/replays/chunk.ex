defmodule Chronogame.Replays.Chunk do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "replay_chunks" do
    field :install_id, :string
    field :session_id, :string
    field :attempt_id, :string
    field :map, :string
    field :map_version, :string
    field :seq, :integer
    field :started_at, :utc_datetime_usec
    field :t_min, :integer
    field :t_max, :integer
    field :byte_size, :integer
    field :storage_key, :string
    field :viewport, :map, default: %{}
    field :bounds, :map, default: %{}

    belongs_to :game, Chronogame.Games.Game
    belongs_to :player, Chronogame.Players.Player

    timestamps(type: :utc_datetime)
  end

  def changeset(chunk, attrs) do
    chunk
    |> cast(attrs, [
      :game_id,
      :player_id,
      :install_id,
      :session_id,
      :attempt_id,
      :map,
      :map_version,
      :seq,
      :started_at,
      :t_min,
      :t_max,
      :byte_size,
      :storage_key,
      :viewport,
      :bounds
    ])
    |> validate_required([
      :game_id,
      :session_id,
      :seq,
      :started_at,
      :byte_size,
      :storage_key
    ])
    |> unique_constraint([:game_id, :session_id, :seq])
  end
end
