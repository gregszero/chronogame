defmodule ChronogameWeb.Api.PrivacyController do
  use ChronogameWeb, :controller

  alias Chronogame.Players
  alias Chronogame.Privacy

  def opt_out(conn, params) do
    game = conn.assigns.current_game
    install_id = params["install_id"] || params["player_id"]
    opted_out? = params["analytics_opt_out"] not in [false, "false", "0", 0]

    if is_binary(install_id) and install_id != "" do
      {:ok, player} = Players.set_opt_out(game.id, install_id, opted_out?)
      json(conn, %{install_id: player.install_id, analytics_opt_out: player.analytics_opt_out})
    else
      conn |> put_status(:unprocessable_entity) |> json(%{error: "install_id is required"})
    end
  end

  def delete_player(conn, params) do
    game = conn.assigns.current_game
    install_id = params["install_id"] || params["player_id"]

    if is_binary(install_id) and install_id != "" do
      case Privacy.request_deletion(game, install_id) do
        {:ok, job} ->
          conn |> put_status(:accepted) |> json(%{status: "queued", job_id: job.id})

        {:error, :not_found} ->
          conn |> put_status(:not_found) |> json(%{error: "player not found"})

        {:error, reason} ->
          conn |> put_status(:unprocessable_entity) |> json(%{error: inspect(reason)})
      end
    else
      conn |> put_status(:unprocessable_entity) |> json(%{error: "install_id is required"})
    end
  end
end
