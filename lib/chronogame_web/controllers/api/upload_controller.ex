defmodule ChronogameWeb.Api.UploadController do
  use ChronogameWeb, :controller

  alias Chronogame.Storage

  def put(conn, %{"token" => token}) do
    case Storage.verify_token(token) do
      {:ok, payload} ->
        key = payload[:key] || payload["key"]

        content_type =
          payload[:content_type] || payload["content_type"] || "application/octet-stream"

        case read_capped(conn) do
          {:ok, body, conn} ->
            case Storage.put(key, body, content_type) do
              {:ok, _} ->
                send_resp(conn, 200, "")

              {:error, :too_large} ->
                conn
                |> put_status(413)
                |> json(%{
                  error: "upload exceeds size cap",
                  max_bytes: Storage.max_upload_bytes()
                })

              {:error, reason} ->
                conn |> put_status(:bad_gateway) |> json(%{error: inspect(reason)})
            end

          {:error, :too_large, conn} ->
            conn
            |> put_status(413)
            |> json(%{error: "upload exceeds size cap", max_bytes: Storage.max_upload_bytes()})
        end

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

  defp read_capped(conn) do
    max = Storage.max_upload_bytes()

    case Plug.Conn.read_body(conn, length: max + 1, read_length: max + 1) do
      {:ok, body, conn} when byte_size(body) <= max ->
        {:ok, body, conn}

      {:ok, _body, conn} ->
        {:error, :too_large, conn}

      {:more, _body, conn} ->
        {:error, :too_large, conn}
    end
  end
end
