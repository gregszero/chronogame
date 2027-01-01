defmodule Chronogame.Maps.GameMap do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "game_maps" do
    field :map_id, :string
    field :version, :string
    field :name, :string
    field :min_x, :float
    field :min_y, :float
    field :max_x, :float
    field :max_y, :float
    field :content_type, :string
    field :byte_size, :integer
    field :storage_key, :string
    field :width, :integer
    field :height, :integer

    belongs_to :game, Chronogame.Games.Game

    timestamps(type: :utc_datetime)
  end

  def changeset(map, attrs) do
    map
    |> cast(attrs, [
      :game_id,
      :map_id,
      :version,
      :name,
      :min_x,
      :min_y,
      :max_x,
      :max_y,
      :content_type,
      :byte_size,
      :storage_key,
      :width,
      :height
    ])
    |> validate_required([
      :game_id,
      :map_id,
      :version,
      :min_x,
      :min_y,
      :max_x,
      :max_y,
      :content_type,
      :byte_size,
      :storage_key
    ])
    |> unique_constraint([:game_id, :map_id, :version])
  end
end
