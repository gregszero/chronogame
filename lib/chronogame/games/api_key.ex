defmodule Chronogame.Games.ApiKey do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "game_api_keys" do
    field :name, :string
    field :key_prefix, :string
    field :key_hash, :string
    field :last_used_at, :utc_datetime
    field :revoked_at, :utc_datetime
    field :raw_key, :string, virtual: true, redact: true

    belongs_to :game, Chronogame.Games.Game

    timestamps(type: :utc_datetime)
  end

  def changeset(api_key, attrs) do
    api_key
    |> cast(attrs, [:game_id, :name, :key_prefix, :key_hash, :last_used_at, :revoked_at])
    |> validate_required([:game_id, :name, :key_prefix, :key_hash])
    |> unique_constraint(:key_hash)
  end

  def active?(%__MODULE__{revoked_at: nil}), do: true
  def active?(_), do: false
end
