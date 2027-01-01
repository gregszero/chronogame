defmodule ChronogameWeb.Plugs.Cors do
  @moduledoc """
  CORS for browser game clients.

  Native clients that omit `Origin` are left unchanged. Browser requests must
  match the authenticated game's origin allowlist. Preflight requests that do
  not yet carry an API key are allowed when the origin is on any game's list.
  """

  import Plug.Conn
  alias Chronogame.Games

  def init(opts), do: opts

  def call(conn, opts) do
    origin = List.first(get_req_header(conn, "origin"))
    enforce? = Keyword.get(opts, :enforce, false)

    cond do
      is_nil(origin) or origin == "" ->
        maybe_halt_options(conn)

      allowed_origin?(conn, origin) ->
        conn
        |> put_cors_headers(origin)
        |> maybe_halt_options()

      enforce? ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(403, Jason.encode!(%{error: "origin not allowed"}))
        |> halt()

      true ->
        maybe_halt_options(conn)
    end
  end

  defp allowed_origin?(conn, origin) do
    cond do
      game = conn.assigns[:current_game] ->
        Games.origin_allowed?(game, origin)

      project_id = conn.path_params["project_id"] || conn.params["project_id"] ->
        case Games.get_game_by_sentry_project_id(project_id) do
          nil -> Games.origin_allowed_for_any_game?(origin)
          game -> Games.origin_allowed?(game, origin)
        end

      true ->
        case peek_game(conn) do
          %{} = game -> Games.origin_allowed?(game, origin)
          _ -> Games.origin_allowed_for_any_game?(origin)
        end
    end
  end

  defp peek_game(conn) do
    case extract_key(conn) do
      nil ->
        nil

      key ->
        case Games.authenticate_api_key(key) do
          {:ok, game, _} -> game
          _ -> nil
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

  defp put_cors_headers(conn, origin) do
    conn
    |> put_resp_header("access-control-allow-origin", origin)
    |> put_resp_header("vary", "Origin")
    |> put_resp_header(
      "access-control-allow-headers",
      "content-type,x-sentry-auth,x-api-key,authorization,content-encoding"
    )
    |> put_resp_header("access-control-allow-methods", "GET,POST,PUT,OPTIONS")
    |> put_resp_header("access-control-max-age", "600")
  end

  defp maybe_halt_options(conn) do
    if conn.method == "OPTIONS" do
      conn |> send_resp(204, "") |> halt()
    else
      conn
    end
  end
end
