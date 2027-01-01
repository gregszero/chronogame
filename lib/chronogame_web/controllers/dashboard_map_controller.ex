defmodule ChronogameWeb.DashboardMapController do
  use ChronogameWeb, :controller

  alias Chronogame.Maps
  alias Chronogame.Maps.GameMap
  alias Chronogame.Repo

  def show(conn, %{"id" => id}) do
    case Repo.get(GameMap, id) do
      nil ->
        send_resp(conn, 404, "not found")

      map ->
        case Maps.get_image(map) do
          {:ok, body} ->
            conn
            |> put_resp_content_type(map.content_type)
            |> put_resp_header("cache-control", "private, max-age=60")
            |> send_resp(200, body)

          {:error, _} ->
            send_resp(conn, 404, "not found")
        end
    end
  end
end
