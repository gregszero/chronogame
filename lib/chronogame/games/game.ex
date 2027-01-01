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
    field :cors_origins, {:array, :string}, default: []
    field :strict_event_schema, :boolean, default: false
    field :replays_enabled, :boolean, default: true
    field :replays_sample_rate, :float, default: 1.0

    has_many :api_keys, Chronogame.Games.ApiKey
    has_many :players, Chronogame.Players.Player
    has_many :event_schemas, Chronogame.Games.EventSchema

    timestamps(type: :utc_datetime)
  end

  def changeset(game, attrs) do
    game
    |> cast(prepare_attrs(attrs), [
      :name,
      :slug,
      :platforms,
      :sentry_project_id,
      :sentry_public_key,
      :cors_origins,
      :strict_event_schema,
      :replays_enabled,
      :replays_sample_rate
    ])
    |> update_change(:slug, &normalize_slug/1)
    |> update_change(:platforms, &normalize_platforms/1)
    |> update_change(:cors_origins, &normalize_origins/1)
    |> validate_required([:name, :slug, :sentry_project_id, :sentry_public_key])
    |> validate_origins()
    |> validate_number(:replays_sample_rate,
      greater_than_or_equal_to: 0.0,
      less_than_or_equal_to: 1.0
    )
    |> validate_format(:slug, ~r/^[a-z0-9]+(?:-[a-z0-9]+)*$/,
      message: "must be lowercase letters, numbers, and hyphens"
    )
    |> unique_constraint(:slug)
    |> unique_constraint(:sentry_project_id)
    |> unique_constraint(:sentry_public_key)
  end

  defp prepare_attrs(attrs) when is_map(attrs) do
    attrs
    |> stringify_keys()
    |> maybe_split_origins()
  end

  defp prepare_attrs(attrs), do: attrs

  defp stringify_keys(attrs) do
    Map.new(attrs, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp maybe_split_origins(attrs) do
    case Map.get(attrs, "cors_origins") do
      origins when is_binary(origins) ->
        Map.put(attrs, "cors_origins", normalize_origins(origins))

      _ ->
        attrs
    end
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

  defp normalize_origins(nil), do: []

  defp normalize_origins(origins) when is_binary(origins) do
    origins
    |> String.split(["\n", ",", " "], trim: true)
    |> normalize_origins()
  end

  defp normalize_origins(origins) when is_list(origins) do
    origins
    |> Enum.map(&to_string/1)
    |> Enum.map(&String.trim/1)
    |> Enum.map(&String.trim_trailing(&1, "/"))
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp normalize_origins(_), do: []

  defp validate_origins(changeset) do
    origins = get_field(changeset, :cors_origins) || []

    if Enum.all?(origins, &valid_origin?/1) do
      changeset
    else
      add_error(
        changeset,
        :cors_origins,
        "must be exact http(s) origins such as https://www.example.com"
      )
    end
  end

  defp valid_origin?(origin) when is_binary(origin) do
    not String.contains?(origin, "*") and
      case URI.parse(origin) do
        %URI{scheme: scheme, host: host, path: path, query: nil, fragment: nil}
        when scheme in ["http", "https"] and is_binary(host) and host != "" and path in [nil, ""] ->
          true

        _ ->
          false
      end
  end

  defp valid_origin?(_), do: false
end
