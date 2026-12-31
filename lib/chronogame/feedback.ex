defmodule Chronogame.Feedback do
  @moduledoc """
  Player feedback inbox, including optional screenshot uploads.
  """

  import Ecto.Query, warn: false
  alias Chronogame.Repo
  alias Chronogame.Feedback.Entry
  alias Chronogame.Players
  alias Chronogame.Storage

  @pubsub Chronogame.PubSub

  def create(game, attrs) when is_map(attrs) do
    attrs = stringify(attrs)
    install_id = attrs["install_id"] || attrs["player_id"]

    player =
      if is_binary(install_id) and install_id != "" do
        {:ok, player} =
          Players.upsert_from_event(game.id, %{
            install_id: install_id,
            platform: attrs["platform"],
            app_version: attrs["app_version"]
          })

        player
      end

    if player && player.analytics_opt_out do
      {:error, :opted_out}
    else
      params = %{
        game_id: game.id,
        player_id: player && player.id,
        install_id: install_id,
        rating: parse_rating(attrs["rating"]),
        body: attrs["text"] || attrs["body"] || attrs["message"],
        screenshot_key: attrs["screenshot_key"],
        app_version: attrs["app_version"],
        build: attrs["build"] || attrs["build_version"],
        context: attrs["context"] || %{}
      }

      case %Entry{} |> Entry.changeset(params) |> Repo.insert() do
        {:ok, entry} ->
          entry = Repo.preload(entry, [:game, :player])
          Phoenix.PubSub.broadcast(@pubsub, "feedback:all", {:new_feedback, entry})
          Phoenix.PubSub.broadcast(@pubsub, "feedback:#{game.id}", {:new_feedback, entry})
          Phoenix.PubSub.broadcast(@pubsub, "dashboard:all", {:metrics_tick, game.id})
          {:ok, entry}

        other ->
          other
      end
    end
  end

  def list(game_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)

    Repo.all(
      from f in Entry,
        where: f.game_id == ^game_id,
        order_by: [desc: f.inserted_at],
        limit: ^limit,
        preload: [:player]
    )
  end

  def list_recent(game_id \\ nil, limit \\ 6) do
    query =
      from f in Entry,
        order_by: [desc: f.inserted_at],
        limit: ^limit,
        preload: [:game, :player]

    query = if game_id, do: from(f in query, where: f.game_id == ^game_id), else: query
    Repo.all(query)
  end

  def prepare_screenshot_upload(game, filename, content_type) do
    ext = filename |> Path.extname() |> String.downcase()
    ext = if ext in [".png", ".jpg", ".jpeg", ".webp", ".gif"], do: ext, else: ".bin"
    key = "feedback/#{game.slug}/#{Ecto.UUID.generate()}#{ext}"
    Storage.presign_put(key, content_type: content_type || "application/octet-stream")
  end

  def screenshot_url(nil), do: nil

  def screenshot_url(key) do
    case Storage.presign_get(key) do
      {:ok, url} -> url
      _ -> nil
    end
  end

  defp stringify(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp parse_rating(nil), do: nil
  defp parse_rating(value) when is_integer(value), do: value

  defp parse_rating(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp parse_rating(_), do: nil
end
