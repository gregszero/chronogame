defmodule Chronogame.Games do
  @moduledoc """
  Games, ingest API keys, and Sentry DSN mapping.
  """

  import Ecto.Query, warn: false
  alias Chronogame.Repo
  alias Chronogame.Games.{ApiKey, Game}

  def list_games do
    Repo.all(from g in Game, order_by: [asc: g.name])
  end

  def get_game!(id), do: Repo.get!(Game, id)

  def get_game_by_slug(slug) when is_binary(slug), do: Repo.get_by(Game, slug: slug)
  def get_game_by_slug(_), do: nil

  def get_game_by_slug!(slug), do: Repo.get_by!(Game, slug: slug)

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
