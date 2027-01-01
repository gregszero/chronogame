defmodule Chronogame.Games.EventSchema do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "event_schemas" do
    field :name, :string
    field :required_props, {:array, :string}, default: []

    belongs_to :game, Chronogame.Games.Game

    timestamps(type: :utc_datetime)
  end

  def changeset(schema, attrs) do
    schema
    |> cast(attrs, [:game_id, :name, :required_props])
    |> update_change(:name, &normalize_name/1)
    |> update_change(:required_props, &normalize_props/1)
    |> validate_required([:game_id, :name])
    |> validate_length(:name, min: 1, max: 120)
    |> unique_constraint([:game_id, :name])
  end

  defp normalize_name(nil), do: nil

  defp normalize_name(name) do
    name |> to_string() |> String.trim() |> String.slice(0, 120)
  end

  defp normalize_props(nil), do: []

  defp normalize_props(props) when is_binary(props) do
    props
    |> String.split([",", "\n"], trim: true)
    |> normalize_props()
  end

  defp normalize_props(props) when is_list(props) do
    props
    |> Enum.map(&to_string/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp normalize_props(_), do: []
end
