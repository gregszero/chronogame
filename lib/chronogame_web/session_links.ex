defmodule ChronogameWeb.SessionLinks do
  @moduledoc false

  def path(game_slug, session_id)
      when is_binary(game_slug) and is_binary(session_id) and session_id != "" do
    "/dashboard/games/#{game_slug}/sessions/#{URI.encode(session_id)}"
  end

  def path(_, _), do: nil

  def slug_for(event, current_game) do
    cond do
      current_game && current_game.slug -> current_game.slug
      match?(%{game: %{slug: slug}} when is_binary(slug), event) -> event.game.slug
      match?(%{game_slug: slug} when is_binary(slug), event) -> event.game_slug
      true -> nil
    end
  end
end
