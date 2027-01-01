defmodule Chronogame.Experiments.Assignment do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "experiment_assignments" do
    field :player_key, :string
    field :variant_key, :string
    field :assignment_version, :integer
    field :platform, :string
    field :app_version, :string
    field :assigned_at, :utc_datetime_usec

    belongs_to :game, Chronogame.Games.Game
    belongs_to :experiment, Chronogame.Experiments.Experiment

    timestamps(type: :utc_datetime)
  end

  def changeset(assignment, attrs) do
    assignment
    |> cast(attrs, [
      :game_id,
      :experiment_id,
      :player_key,
      :variant_key,
      :assignment_version,
      :platform,
      :app_version,
      :assigned_at
    ])
    |> validate_required([
      :game_id,
      :experiment_id,
      :player_key,
      :variant_key,
      :assignment_version,
      :assigned_at
    ])
    |> unique_constraint([:experiment_id, :player_key])
  end
end
