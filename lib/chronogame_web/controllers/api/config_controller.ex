defmodule ChronogameWeb.Api.ConfigController do
  use ChronogameWeb, :controller

  alias Chronogame.Games

  def show(conn, _params) do
    game = conn.assigns.current_game
    json(conn, Games.sdk_config(game, request_host(conn)))
  end

  defp request_host(conn) do
    if conn.port in [80, 443] do
      conn.host
    else
      "#{conn.host}:#{conn.port}"
    end
  end
end
