defmodule ChronogameWeb.Plugs.ApiKeyAuth do
  @moduledoc false
  import Plug.Conn
  alias Chronogame.Games

  def init(opts), do: opts

  def call(conn, _opts) do
    case extract_key(conn) do
      nil ->
        unauthorized(conn)

      key ->
        case Games.authenticate_api_key(key) do
          {:ok, game, api_key} ->
            conn
            |> assign(:current_game, game)
            |> assign(:current_api_key, api_key)

          {:error, _} ->
            unauthorized(conn)
        end
    end
  end

  defp extract_key(conn) do
    cond do
      key = List.first(get_req_header(conn, "x-api-key")) ->
        key

      auth = List.first(get_req_header(conn, "authorization")) ->
        case String.split(auth, " ", parts: 2) do
          [scheme, token] ->
            if String.downcase(scheme) in ["bearer", "token"], do: String.trim(token), else: nil

          _ ->
            nil
        end

      true ->
        nil
    end
  end

  defp unauthorized(conn) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(401, Jason.encode!(%{error: "unauthorized"}))
    |> halt()
  end
end
