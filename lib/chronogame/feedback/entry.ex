defmodule Chronogame.Feedback.Entry do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "feedback_entries" do
    field :install_id, :string
    field :rating, :integer
    field :body, :string
    field :screenshot_key, :string
    field :app_version, :string
    field :build, :string
    field :map_id, :string
    field :context, :map, default: %{}

    belongs_to :game, Chronogame.Games.Game
    belongs_to :player, Chronogame.Players.Player

    timestamps(type: :utc_datetime)
  end

  def changeset(entry, attrs) do
    entry
    |> cast(attrs, [
      :game_id,
      :player_id,
      :install_id,
      :rating,
      :body,
      :screenshot_key,
      :app_version,
      :build,
      :map_id,
      :context
    ])
    |> validate_required([:game_id])
    |> validate_number(:rating, greater_than_or_equal_to: 1, less_than_or_equal_to: 5)
    |> validate_length(:body, max: 8_000)
    |> validate_length(:map_id, max: 120)
  end
end
