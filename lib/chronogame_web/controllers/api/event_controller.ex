defmodule ChronogameWeb.Api.EventController do
  use ChronogameWeb, :controller

  alias Chronogame.Analytics

  def create(conn, params) do
    game = conn.assigns.current_game

    case Analytics.ingest_batch(game, params) do
      {:ok, result} ->
        conn
        |> put_status(:accepted)
        |> json(result)

      {:error, :empty_batch} ->
        conn |> put_status(:unprocessable_entity) |> json(%{error: "events batch is empty"})

      {:error, :batch_too_large} ->
        conn |> put_status(:unprocessable_entity) |> json(%{error: "batch exceeds 100 events"})
    end
  end
end
