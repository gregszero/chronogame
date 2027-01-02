defmodule ChronogameWeb.DashboardHooks do
  import Phoenix.Component
  import Phoenix.LiveView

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
      |> assign(:current_path, nil)
      |> attach_hook(:dashboard_current_path, :handle_params, &put_current_path/3)

    {:cont, socket}
  end

  defp put_current_path(_params, uri, socket) do
    {:cont, assign(socket, :current_path, URI.parse(uri).path)}
  end
end
