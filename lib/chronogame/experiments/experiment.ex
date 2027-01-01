defmodule Chronogame.Experiments.Experiment do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @statuses ~w(draft running stopped)
  @key_re ~r/^[a-z][a-z0-9_]{0,63}$/

  schema "experiments" do
    field :key, :string
    field :name, :string
    field :description, :string
    field :status, :string, default: "draft"
    field :assignment_version, :integer, default: 1
    field :targeting_platforms, {:array, :string}, default: []
    field :targeting_min_app_version, :string
    field :targeting_max_app_version, :string
    field :primary_metrics, {:array, :string}, default: []
    field :started_at, :utc_datetime_usec
    field :stopped_at, :utc_datetime_usec

    belongs_to :game, Chronogame.Games.Game
    has_many :variants, Chronogame.Experiments.Variant
    has_many :assignments, Chronogame.Experiments.Assignment
    has_many :exposures, Chronogame.Experiments.Exposure

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  def changeset(experiment, attrs) do
    experiment
    |> cast(prepare_attrs(attrs), [
      :game_id,
      :key,
      :name,
      :description,
      :status,
      :assignment_version,
      :targeting_platforms,
      :targeting_min_app_version,
      :targeting_max_app_version,
      :primary_metrics,
      :started_at,
      :stopped_at
    ])
    |> update_change(:key, &normalize_key/1)
    |> update_change(:name, &trim_to_nil/1)
    |> update_change(:targeting_platforms, &normalize_list/1)
    |> update_change(:targeting_min_app_version, &trim_to_nil/1)
    |> update_change(:targeting_max_app_version, &trim_to_nil/1)
    |> update_change(:primary_metrics, &normalize_list/1)
    |> validate_required([:game_id, :key, :name, :status])
    |> validate_format(:key, @key_re,
      message: "must start with a letter and use lowercase letters, numbers, and underscores"
    )
    |> validate_inclusion(:status, @statuses)
    |> validate_number(:assignment_version, greater_than: 0)
    |> unique_constraint([:game_id, :key])
  end

  defp prepare_attrs(attrs) when is_map(attrs) do
    attrs
    |> stringify_attrs()
    |> split_list_field("primary_metrics")
    |> split_list_field("targeting_platforms")
  end

  defp prepare_attrs(attrs), do: attrs

  defp stringify_attrs(attrs) do
    Map.new(attrs, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp split_list_field(attrs, field) do
    case Map.get(attrs, field) do
      value when is_binary(value) -> Map.put(attrs, field, normalize_list(value))
      _ -> attrs
    end
  end

  defp normalize_key(nil), do: nil

  defp normalize_key(key) do
    key
    |> to_string()
    |> String.trim()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9_]+/, "_")
    |> String.trim("_")
  end

  defp normalize_list(nil), do: []

  defp normalize_list(value) when is_binary(value) do
    value
    |> String.split([",", "\n"], trim: true)
    |> normalize_list()
  end

  defp normalize_list(values) when is_list(values) do
    values
    |> Enum.map(&to_string/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp normalize_list(_), do: []

  defp trim_to_nil(nil), do: nil

  defp trim_to_nil(value) do
    case value |> to_string() |> String.trim() do
      "" -> nil
      trimmed -> trimmed
    end
  end
end
