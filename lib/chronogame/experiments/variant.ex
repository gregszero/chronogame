defmodule Chronogame.Experiments.Variant do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @key_re ~r/^[a-z][a-z0-9_]{0,63}$/

  schema "experiment_variants" do
    field :key, :string
    field :name, :string
    field :weight, :integer, default: 1
    field :params, :map, default: %{}
    field :is_control, :boolean, default: false

    belongs_to :experiment, Chronogame.Experiments.Experiment

    timestamps(type: :utc_datetime)
  end

  def changeset(variant, attrs) do
    variant
    |> cast(prepare_attrs(attrs), [:experiment_id, :key, :name, :weight, :params, :is_control])
    |> update_change(:key, &normalize_key/1)
    |> update_change(:name, &trim_name/1)
    |> update_change(:params, &normalize_params/1)
    |> validate_required([:experiment_id, :key, :name, :weight])
    |> validate_format(:key, @key_re,
      message: "must start with a letter and use lowercase letters, numbers, and underscores"
    )
    |> validate_number(:weight, greater_than: 0)
    |> unique_constraint([:experiment_id, :key])
  end

  defp prepare_attrs(attrs) when is_map(attrs) do
    Map.new(attrs, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp prepare_attrs(attrs), do: attrs

  defp normalize_key(nil), do: nil

  defp normalize_key(key) do
    key
    |> to_string()
    |> String.trim()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9_]+/, "_")
    |> String.trim("_")
  end

  defp trim_name(nil), do: nil
  defp trim_name(name), do: name |> to_string() |> String.trim()

  defp normalize_params(params) when is_map(params), do: params

  defp normalize_params(params) when is_binary(params) do
    case Jason.decode(params) do
      {:ok, map} when is_map(map) -> map
      _ -> params
    end
  end

  defp normalize_params(_), do: %{}
end
