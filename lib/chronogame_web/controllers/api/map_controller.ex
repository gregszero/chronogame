defmodule ChronogameWeb.Api.MapController do
  use ChronogameWeb, :controller

  alias Chronogame.Maps

  def upload(conn, %{"map_id" => map_id} = params) do
    game = conn.assigns.current_game

    with {:ok, image, content_type} <- read_image(params),
         {:ok, meta} <- read_meta(params),
         {:ok, map} <- Maps.put_map(game, map_id, image, content_type, meta) do
      json(conn, %{
        map_id: map.map_id,
        version: map.version,
        name: map.name,
        bounds: %{min_x: map.min_x, min_y: map.min_y, max_x: map.max_x, max_y: map.max_y}
      })
    else
      {:error, :too_large} ->
        conn |> put_status(413) |> json(%{error: "map image exceeds 8 MB"})

      {:error, :image_too_large} ->
        conn |> put_status(:unprocessable_entity) |> json(%{error: "longest side exceeds 2048px"})

      {:error, reason} ->
        conn |> put_status(:unprocessable_entity) |> json(%{error: inspect(reason)})
    end
  end

  defp read_image(%{"image" => %Plug.Upload{} = upload}) do
    {:ok, File.read!(upload.path), upload.content_type || "application/octet-stream"}
  end

  defp read_image(_), do: {:error, :missing_image}

  defp read_meta(%{"meta" => meta}) when is_binary(meta) do
    case Jason.decode(meta) do
      {:ok, map} when is_map(map) -> {:ok, map}
      _ -> {:error, :invalid_meta}
    end
  end

  defp read_meta(%{"meta" => meta}) when is_map(meta), do: {:ok, meta}
  defp read_meta(params), do: {:ok, params}
end
