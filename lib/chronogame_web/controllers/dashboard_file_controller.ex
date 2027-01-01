defmodule ChronogameWeb.DashboardFileController do
  use ChronogameWeb, :controller

  alias Chronogame.Storage

  def show(conn, %{"path" => parts}) when is_list(parts) do
    key = Enum.join(parts, "/")

    cond do
      key == "" or String.contains?(key, "..") ->
        send_resp(conn, 400, "invalid path")

      true ->
        case Storage.get(key) do
          {:ok, body} ->
            conn
            |> put_resp_content_type(content_type_for(key))
            |> put_resp_header("cache-control", "private, max-age=60")
            |> send_resp(200, body)

          {:error, _} ->
            send_resp(conn, 404, "not found")
        end
    end
  end

  def show(conn, _params), do: send_resp(conn, 400, "invalid path")

  defp content_type_for(key) do
    case Path.extname(key) |> String.downcase() do
      ".png" -> "image/png"
      ".jpg" -> "image/jpeg"
      ".jpeg" -> "image/jpeg"
      ".webp" -> "image/webp"
      ".gif" -> "image/gif"
      _ -> "application/octet-stream"
    end
  end
end
