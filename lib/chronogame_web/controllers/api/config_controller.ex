defmodule ChronogameWeb.Api.ConfigController do
  use ChronogameWeb, :controller

  alias Chronogame.Games

  def show(conn, params) do
    game = conn.assigns.current_game
    config = Games.sdk_config(game, request_host(conn))
    json(conn, maybe_put_experiments(config, game, params))
  end

  defp maybe_put_experiments(config, game, params) do
    player_id = params["player_id"] || params["install_id"]

    if is_binary(player_id) and String.trim(player_id) != "" do
      {:ok, assignment} =
        Chronogame.Experiments.assign_player(game, player_id,
          platform: params["platform"],
          app_version: params["app_version"]
        )

      Map.put(config, :experiments, assignment)
    else
      config
    end
  end

  defp request_host(conn) do
    if conn.port in [80, 443] do
      conn.host
    else
      "#{conn.host}:#{conn.port}"
    end
  end
end
