defmodule ChronogameWeb.Api.FeedbackController do
  use ChronogameWeb, :controller

  alias Chronogame.Feedback

  def create(conn, params) do
    game = conn.assigns.current_game

    case Feedback.create(game, params) do
      {:ok, entry} ->
        conn
        |> put_status(:created)
        |> json(%{
          id: entry.id,
          rating: entry.rating,
          map_id: entry.map_id,
          kind: entry.kind,
          session_id: entry.session_id,
          attempt_id: entry.attempt_id
        })

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{error: "invalid feedback", details: translate_errors(changeset)})
    end
  end

  def upload(conn, params) do
    game = conn.assigns.current_game
    filename = params["filename"] || "screenshot.png"
    content_type = params["content_type"] || "image/png"

    case Feedback.prepare_screenshot_upload(game, filename, content_type) do
      {:ok, upload} ->
        json(conn, upload)

      {:error, :disabled} ->
        conn |> put_status(:service_unavailable) |> json(%{error: "uploads disabled"})

      {:error, reason} ->
        conn |> put_status(:bad_gateway) |> json(%{error: inspect(reason)})
    end
  end

  defp translate_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
      Enum.reduce(opts, msg, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", to_string(value))
      end)
    end)
  end
end
