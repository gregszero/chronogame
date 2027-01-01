defmodule Chronogame.Games do
  @moduledoc """
  Games, ingest API keys, and Sentry DSN mapping.
  """

  import Ecto.Query, warn: false
  alias Chronogame.Repo
  alias Chronogame.Games.{ApiKey, EventSchema, Game}

  def list_games do
    Repo.all(from g in Game, order_by: [asc: g.name])
  end

  def get_game!(id), do: Repo.get!(Game, id)

  def get_game_by_slug(slug) when is_binary(slug), do: Repo.get_by(Game, slug: slug)
  def get_game_by_slug(_), do: nil

  def get_game_by_slug!(slug), do: Repo.get_by!(Game, slug: slug)

  def get_game_by_sentry_project_id(project_id) do
    case parse_project_id(project_id) do
      {project_id, ""} -> Repo.get_by(Game, sentry_project_id: project_id)
      _ -> nil
    end
  end

  def get_game_by_sentry(project_id, public_key) do
    with {project_id, ""} <- parse_project_id(project_id),
         true <- is_binary(public_key) do
      Repo.get_by(Game, sentry_project_id: project_id, sentry_public_key: public_key)
    else
      _ -> nil
    end
  end

  def create_game(attrs) do
    Repo.transact(fn ->
      project_id = next_sentry_project_id()
      public_key = random_hex(16)

      attrs =
        attrs
        |> stringify_keys()
        |> Map.put("sentry_project_id", project_id)
        |> Map.put("sentry_public_key", public_key)
        |> Map.put_new("slug", attrs[:slug] || attrs["slug"] || attrs[:name] || attrs["name"])

      with {:ok, game} <- %Game{} |> Game.changeset(attrs) |> Repo.insert(),
           {:ok, api_key} <- insert_api_key(game, "default") do
        {:ok, %{game | api_keys: [api_key]}}
      end
    end)
  end

  def update_game(%Game{} = game, attrs) do
    game
    |> Game.changeset(attrs)
    |> Repo.update()
  end

  def change_game(%Game{} = game, attrs \\ %{}) do
    Game.changeset(game, attrs)
  end

  def list_api_keys(%Game{} = game) do
    Repo.all(from k in ApiKey, where: k.game_id == ^game.id, order_by: [desc: k.inserted_at])
  end

  def create_api_key(%Game{} = game, name \\ "rotated") do
    insert_api_key(game, name)
  end

  def rotate_api_key(%ApiKey{} = key) do
    Repo.transact(fn ->
      {:ok, _} =
        key
        |> ApiKey.changeset(%{revoked_at: DateTime.utc_now(:second)})
        |> Repo.update()

      game = get_game!(key.game_id)
      insert_api_key(game, key.name)
    end)
  end

  def revoke_api_key(%ApiKey{} = key) do
    key
    |> ApiKey.changeset(%{revoked_at: DateTime.utc_now(:second)})
    |> Repo.update()
  end

  def authenticate_api_key(raw_key) when is_binary(raw_key) do
    hash = hash_key(raw_key)

    query =
      from k in ApiKey,
        join: g in assoc(k, :game),
        where: k.key_hash == ^hash and is_nil(k.revoked_at),
        preload: [game: g]

    case Repo.one(query) do
      nil ->
        {:error, :unauthorized}

      key ->
        now = DateTime.utc_now(:second)

        if is_nil(key.last_used_at) or DateTime.diff(now, key.last_used_at, :second) >= 60 do
          key
          |> ApiKey.changeset(%{last_used_at: now})
          |> Repo.update()
        end

        {:ok, key.game, key}
    end
  end

  def authenticate_api_key(_), do: {:error, :unauthorized}

  def sentry_dsn(%Game{} = game, host) do
    "#{dsn_scheme(host)}://#{game.sentry_public_key}@#{host}/#{game.sentry_project_id}"
  end

  def sdk_config(%Game{} = game, host) do
    %{
      slug: game.slug,
      name: game.name,
      platforms: game.platforms || [],
      sentry_dsn: sentry_dsn(game, host),
      sentry_project_id: game.sentry_project_id,
      strict_event_schema: game.strict_event_schema || false,
      cors_origins: game.cors_origins || [],
      endpoints: %{
        config: "/api/v1/config",
        events: "/api/v1/events",
        feedback: "/api/v1/feedback",
        feedback_uploads: "/api/v1/feedback/uploads",
        privacy_opt_out: "/api/v1/privacy/opt-out",
        privacy_delete: "/api/v1/privacy/delete",
        sentry_envelope: "/api/#{game.sentry_project_id}/envelope"
      }
    }
  end

  def origin_allowed?(%Game{} = game, origin) when is_binary(origin) do
    Enum.any?(game.cors_origins || [], &origin_matches?(&1, origin))
  end

  def origin_allowed?(_, _), do: false

  def origin_allowed_for_any_game?(origin) when is_binary(origin) do
    normalized = normalize_origin(origin)

    Game
    |> Repo.all()
    |> Enum.any?(&origin_allowed?(&1, normalized))
  end

  def origin_allowed_for_any_game?(_), do: false

  def list_event_schemas(%Game{} = game) do
    Repo.all(from s in EventSchema, where: s.game_id == ^game.id, order_by: [asc: s.name])
  end

  def get_event_schema(game_id, name) when is_binary(name) do
    Repo.get_by(EventSchema, game_id: game_id, name: String.trim(name))
  end

  def event_schema_count(game_id) do
    Repo.aggregate(from(s in EventSchema, where: s.game_id == ^game_id), :count)
  end

  def upsert_event_schema(%Game{} = game, attrs) do
    attrs = stringify_keys(attrs) |> Map.put("game_id", game.id)
    name = attrs["name"] |> to_string_safe() |> String.trim()

    case get_event_schema(game.id, name) do
      nil ->
        %EventSchema{} |> EventSchema.changeset(attrs) |> Repo.insert()

      schema ->
        schema |> EventSchema.changeset(attrs) |> Repo.update()
    end
  end

  def delete_event_schema(%EventSchema{} = schema), do: Repo.delete(schema)

  def delete_event_schema(game_id, id) do
    case Repo.get_by(EventSchema, id: id, game_id: game_id) do
      nil -> {:error, :not_found}
      schema -> Repo.delete(schema)
    end
  end

  def normalize_origin(origin) when is_binary(origin) do
    origin
    |> String.trim()
    |> String.trim_trailing("/")
    |> String.downcase()
  end

  def normalize_origin(_), do: nil

  def origin_matches?(pattern, origin) when is_binary(pattern) and is_binary(origin) do
    with {:ok, allowed} <- parse_origin(pattern, allow_wildcards?: true),
         {:ok, incoming} <- parse_origin(origin, allow_wildcards?: false) do
      allowed.scheme == incoming.scheme and
        host_matches?(allowed, incoming) and
        port_matches?(allowed, incoming)
    else
      _ -> false
    end
  end

  def origin_matches?(_, _), do: false

  def parse_origin(origin, opts \\ []) when is_binary(origin) do
    allow_wildcards? = Keyword.get(opts, :allow_wildcards?, false)
    value = normalize_origin(origin)

    case Regex.run(
           ~r/^(https?):\/\/(\*\.)?([a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)*)(?::(\d+|\*))?$/,
           value
         ) do
      [_, scheme, wildcard, host, port] ->
        build_parsed_origin(scheme, wildcard == "*.", host, port, allow_wildcards?)

      [_, scheme, wildcard, host] ->
        build_parsed_origin(scheme, wildcard == "*.", host, nil, allow_wildcards?)

      _ ->
        :error
    end
  end

  defp build_parsed_origin(scheme, wildcard?, host, port, allow_wildcards?) do
    cond do
      wildcard? and not allow_wildcards? ->
        :error

      port == "*" and not allow_wildcards? ->
        :error

      String.contains?(host, "*") ->
        :error

      true ->
        {:ok,
         %{
           scheme: scheme,
           wildcard?: wildcard?,
           host: host,
           port: parse_origin_port(scheme, port)
         }}
    end
  end

  defp parse_origin_port(_scheme, "*"), do: :any
  defp parse_origin_port(_scheme, port) when is_binary(port), do: String.to_integer(port)
  defp parse_origin_port("https", nil), do: 443
  defp parse_origin_port("http", nil), do: 80

  defp host_matches?(%{wildcard?: true, host: parent}, %{host: host}) do
    String.ends_with?(host, "." <> parent) and host != parent
  end

  defp host_matches?(%{host: host}, %{host: host}), do: true
  defp host_matches?(_, _), do: false

  defp port_matches?(%{port: :any}, _incoming), do: true
  defp port_matches?(%{port: port}, %{port: port}), do: true
  defp port_matches?(_, _), do: false

  def hash_key(raw_key) do
    :crypto.hash(:sha256, raw_key) |> Base.encode16(case: :lower)
  end

  defp insert_api_key(game, name) do
    raw = "cg_" <> Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)
    prefix = String.slice(raw, 0, 10)

    %ApiKey{}
    |> ApiKey.changeset(%{
      game_id: game.id,
      name: name,
      key_prefix: prefix,
      key_hash: hash_key(raw)
    })
    |> Repo.insert()
    |> case do
      {:ok, key} -> {:ok, %{key | raw_key: raw}}
      other -> other
    end
  end

  defp next_sentry_project_id do
    %{rows: [[id]]} = Repo.query!("SELECT nextval('games_sentry_project_id_seq')")
    id
  end

  defp random_hex(bytes) do
    :crypto.strong_rand_bytes(bytes) |> Base.encode16(case: :lower)
  end

  defp parse_project_id(id) when is_integer(id), do: {id, ""}
  defp parse_project_id(id) when is_binary(id), do: Integer.parse(id)
  defp parse_project_id(_), do: :error

  defp to_string_safe(nil), do: ""
  defp to_string_safe(value), do: to_string(value)

  defp stringify_keys(attrs) when is_map(attrs) do
    Map.new(attrs, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp dsn_scheme(host) do
    if String.starts_with?(host, "localhost") or String.starts_with?(host, "127.0.0.1") do
      "http"
    else
      "https"
    end
  end
end
