defmodule ChronogameWeb.SessionLinks do
  @moduledoc false

  def path(game_slug, session_id)
      when is_binary(game_slug) and is_binary(session_id) and session_id != "" do
    "/dashboard/games/#{game_slug}/sessions/#{URI.encode(session_id)}"
  end

  def path(_, _), do: nil

  def replay_path(game_slug, session_id, opts \\ [])

  def replay_path(game_slug, session_id, opts)
      when is_binary(game_slug) and is_binary(session_id) and session_id != "" do
    query =
      %{}
      |> maybe_put_query("seek", opts[:seek_ms])
      |> maybe_put_query("crash", opts[:crash])
      |> maybe_put_query("attempt", opts[:attempt])

    base = path(game_slug, session_id)

    if query == %{} do
      base
    else
      base <> "?" <> URI.encode_query(query)
    end
  end

  def replay_path(_, _, _), do: nil

  def attempt_path(game_slug, session_id, attempt_id)
      when is_binary(attempt_id) and attempt_id != "" do
    replay_path(game_slug, session_id, attempt: attempt_id)
  end

  def attempt_path(_, _, _), do: nil

  defp maybe_put_query(query, _key, nil), do: query
  defp maybe_put_query(query, _key, ""), do: query
  defp maybe_put_query(query, key, value), do: Map.put(query, key, to_string(value))

  def slug_for(event, current_game) do
    cond do
      current_game && current_game.slug -> current_game.slug
      match?(%{game: %{slug: slug}} when is_binary(slug), event) -> event.game.slug
      match?(%{game_slug: slug} when is_binary(slug), event) -> event.game_slug
      true -> nil
    end
  end
end
