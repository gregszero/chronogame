defmodule ChronogameWeb.Api.PerfController do
  use ChronogameWeb, :controller

  alias Chronogame.Performance

  def create(conn, params) do
    game = conn.assigns.current_game

    case Performance.ingest_batch(game, params) do
      {:ok, result} ->
        conn
        |> put_status(:accepted)
        |> json(result)

      {:error, :empty_batch} ->
        conn |> put_status(:unprocessable_entity) |> json(%{error: "performance batch is empty"})

      {:error, :batch_too_large} ->
        conn |> put_status(:unprocessable_entity) |> json(%{error: "batch exceeds 100 samples"})
    end
  end
end
