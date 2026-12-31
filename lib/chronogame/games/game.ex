defmodule Chronogame.Games.Game do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "games" do
    field :name, :string
    field :slug, :string
    field :platforms, {:array, :string}, default: []
    field :sentry_project_id, :integer
    field :sentry_public_key, :string

    has_many :api_keys, Chronogame.Games.ApiKey
    has_many :players, Chronogame.Players.Player

    timestamps(type: :utc_datetime)
  end

  def changeset(game, attrs) do
    game
    |> cast(attrs, [:name, :slug, :platforms, :sentry_project_id, :sentry_public_key])
    |> update_change(:slug, &normalize_slug/1)
    |> update_change(:platforms, &normalize_platforms/1)
    |> validate_required([:name, :slug, :sentry_project_id, :sentry_public_key])
    |> validate_format(:slug, ~r/^[a-z0-9]+(?:-[a-z0-9]+)*$/,
      message: "must be lowercase letters, numbers, and hyphens"
    )
    |> unique_constraint(:slug)
    |> unique_constraint(:sentry_project_id)
    |> unique_constraint(:sentry_public_key)
  end

  defp normalize_slug(nil), do: nil

  defp normalize_slug(slug) do
    slug
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.trim("-")
  end

  defp normalize_platforms(nil), do: []

  defp normalize_platforms(platforms) when is_list(platforms) do
    platforms
    |> Enum.map(&to_string/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp normalize_platforms(platforms) when is_binary(platforms) do
    platforms
    |> String.split([",", " "], trim: true)
    |> normalize_platforms()
  end
end
