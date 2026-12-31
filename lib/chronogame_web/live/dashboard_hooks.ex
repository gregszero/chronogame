defmodule ChronogameWeb.DashboardHooks do
  import Phoenix.Component

  alias Chronogame.Games

  def on_mount(:default, params, _session, socket) do
    games = Games.list_games()
    slug = params["game_slug"]
    current_game = if slug, do: Games.get_game_by_slug(slug), else: nil

    socket =
      socket
      |> assign(:games, games)
      |> assign(:current_game, current_game)
      |> assign(:game_scope, if(current_game, do: current_game.slug, else: "all"))

    {:cont, socket}
  end
end
