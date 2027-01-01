defmodule ChronogameWeb.Api.ExperimentController do
  use ChronogameWeb, :controller

  alias Chronogame.Experiments

  def index(conn, params) do
    game = conn.assigns.current_game
    player_id = params["player_id"] || params["install_id"]

    opts = [
      platform: params["platform"],
      app_version: params["app_version"]
    ]

    case Experiments.assign_player(game, player_id, opts) do
      {:ok, body} ->
        json(conn, body)

      {:error, :missing_player_id} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: "player_id is required"})
    end
  end
end
