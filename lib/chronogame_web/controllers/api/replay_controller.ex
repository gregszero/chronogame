defmodule ChronogameWeb.Api.ReplayController do
  use ChronogameWeb, :controller

  alias Chronogame.Replays

  def create(conn, params) do
    game = conn.assigns.current_game
    raw = raw_json(conn, params)
    payload = decode_payload(raw, params)

    cond do
      game.replays_enabled == false ->
        case Replays.ingest_chunk(game, payload, raw) do
          {:ok, result} ->
            conn |> put_status(:accepted) |> json(result)

          {:error, reason} ->
            conn
            |> put_status(:unprocessable_entity)
            |> json(%{status: "rejected", reason: inspect(reason)})
        end

      byte_size(raw) > Replays.max_chunk_bytes() ->
        conn
        |> put_status(413)
        |> json(%{error: "chunk exceeds size cap", max_bytes: Replays.max_chunk_bytes()})

      true ->
        case Replays.ingest_chunk(game, payload, raw) do
          {:ok, result} ->
            conn |> put_status(:accepted) |> json(result)

          {:error, :too_large} ->
            conn
            |> put_status(413)
            |> json(%{error: "chunk exceeds size cap", max_bytes: Replays.max_chunk_bytes()})

          {:error, %{reason: reason}} ->
            conn
            |> put_status(:unprocessable_entity)
            |> json(%{status: "rejected", reason: reason})

          {:error, reason} ->
            conn
            |> put_status(:unprocessable_entity)
            |> json(%{status: "rejected", reason: inspect(reason)})
        end
    end
  end

  defp raw_json(conn, params) do
    cond do
      is_binary(conn.assigns[:raw_body]) and conn.assigns[:raw_body] != "" ->
        conn.assigns[:raw_body]

      map_size(params) > 0 ->
        Jason.encode!(Map.drop(params, ["_csrf_token"]))

      true ->
        ""
    end
  end

  defp decode_payload(raw, params) do
    case Jason.decode(raw) do
      {:ok, map} when is_map(map) -> map
      _ -> params
    end
  end
end
