defmodule ChronogameWeb.Api.UploadController do
  use ChronogameWeb, :controller

  alias Chronogame.Storage

  def put(conn, %{"token" => token}) do
    case Storage.verify_token(token) do
      {:ok, %{key: key} = payload} ->
        {:ok, body, conn} = read_full(conn, "")
        content_type = payload[:content_type] || "application/octet-stream"
        {:ok, _} = Storage.put(key, body, content_type)
        send_resp(conn, 200, "")

      {:ok, %{"key" => key} = payload} ->
        {:ok, body, conn} = read_full(conn, "")
        content_type = payload["content_type"] || "application/octet-stream"
        {:ok, _} = Storage.put(key, body, content_type)
        send_resp(conn, 200, "")

      {:error, _} ->
        conn |> put_status(:forbidden) |> json(%{error: "invalid upload token"})
    end
  end

  def get(conn, %{"token" => token}) do
    case Storage.verify_token(token) do
      {:ok, payload} ->
        key = payload[:key] || payload["key"]

        case Storage.get(key) do
          {:ok, body} ->
            conn
            |> put_resp_content_type("application/octet-stream")
            |> send_resp(200, body)

          {:error, _} ->
            send_resp(conn, 404, "not found")
        end

      {:error, _} ->
        send_resp(conn, 403, "forbidden")
    end
  end

  defp read_full(conn, acc) do
    case Plug.Conn.read_body(conn, length: 20_000_000) do
      {:ok, body, conn} -> {:ok, acc <> body, conn}
      {:more, body, conn} -> read_full(conn, acc <> body)
    end
  end
end
