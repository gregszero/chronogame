defmodule Chronogame.Feedback do
  @moduledoc """
  Player feedback inbox, including optional screenshot uploads.

  Feedback is an explicit player action and is stored even when the player has
  opted out of analytics.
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
    context = stringify_context(attrs["context"] || %{})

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

    params = %{
      game_id: game.id,
      player_id: player && player.id,
      install_id: install_id,
      rating: parse_rating(attrs["rating"]),
      body: attrs["text"] || attrs["body"] || attrs["message"],
      screenshot_key: attrs["screenshot_key"],
      app_version: attrs["app_version"],
      build: attrs["build"] || attrs["build_version"],
      map_id: extract_map_id(attrs, context),
      context: context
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

  def list(game_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)
    map_id = Keyword.get(opts, :map_id)

    query =
      from f in Entry,
        where: f.game_id == ^game_id,
        order_by: [desc: f.inserted_at],
        limit: ^limit,
        preload: [:player]

    query =
      if map_id not in [nil, ""] do
        from f in query, where: f.map_id == ^map_id
      else
        query
      end

    Repo.all(query)
  end

  def list_map_ids(game_id) do
    Repo.all(
      from f in Entry,
        where: f.game_id == ^game_id and not is_nil(f.map_id) and f.map_id != "",
        distinct: true,
        order_by: [asc: f.map_id],
        select: f.map_id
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

    case Storage.presign_put(key, content_type: content_type || "application/octet-stream") do
      {:ok, upload} ->
        {:ok, Map.put(upload, :max_bytes, Storage.max_upload_bytes())}

      other ->
        other
    end
  end

  def screenshot_url(nil), do: nil

  def screenshot_url(key) do
    case Storage.adapter() do
      :s3 ->
        case Storage.presign_get(key) do
          {:ok, url} -> url
          _ -> nil
        end

      :local ->
        "/dashboard/files/" <> key

      _ ->
        nil
    end
  end

  defp extract_map_id(attrs, context) do
    blank_to_nil(
      attrs["map_id"] || attrs["map"] || context["map_id"] || context["map"] || context["level"]
    )
  end

  defp stringify(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp stringify_context(map) when is_map(map), do: stringify(map)
  defp stringify_context(_), do: %{}

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil

  defp blank_to_nil(value),
    do: value |> to_string() |> String.trim() |> then(&if(&1 == "", do: nil, else: &1))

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
