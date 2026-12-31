defmodule ChronogameWeb.SentryController do
  use ChronogameWeb, :controller

  alias Chronogame.Crashes
  alias Chronogame.Games

  def envelope(conn, %{"project_id" => project_id}) do
    handle(conn, project_id, :envelope)
  end

  def store(conn, %{"project_id" => project_id}) do
    handle(conn, project_id, :store)
  end

  def options(conn, _params) do
    send_resp(conn, 204, "")
  end

  defp handle(conn, project_id, mode) do
    with {:ok, public_key} <- fetch_public_key(conn),
         %{} = game <- Games.get_game_by_sentry(project_id, public_key),
         {:ok, body} <- read_payload(conn) do
      result =
        case mode do
          :envelope -> Crashes.ingest_envelope(game, body)
          :store -> Crashes.ingest_store(game, body)
        end

      case result do
        {:ok, %{id: id}} ->
          json(conn, %{id: id})

        {:error, reason} ->
          conn |> put_status(:bad_request) |> json(%{error: inspect(reason)})
      end
    else
      {:error, :missing_key} ->
        conn |> put_status(:forbidden) |> json(%{error: "missing sentry_key"})

      nil ->
        conn |> put_status(:forbidden) |> json(%{error: "unknown project or key"})

      {:error, reason} ->
        conn |> put_status(:bad_request) |> json(%{error: inspect(reason)})
    end
  end

  defp fetch_public_key(conn) do
    key =
      query_key(conn) ||
        header_key(conn) ||
        dsn_key_from_body(conn)

    if is_binary(key) and key != "", do: {:ok, key}, else: {:error, :missing_key}
  end

  defp query_key(conn) do
    conn.query_params["sentry_key"] || conn.params["sentry_key"]
  end

  defp header_key(conn) do
    case List.first(get_req_header(conn, "x-sentry-auth")) do
      nil ->
        nil

      header ->
        header
        |> String.replace_prefix("Sentry ", "")
        |> String.split(",")
        |> Enum.map(&String.trim/1)
        |> Enum.find_value(fn part ->
          case String.split(part, "=", parts: 2) do
            ["sentry_key", value] -> value
            _ -> nil
          end
        end)
    end
  end

  defp dsn_key_from_body(conn) do
    body = conn.assigns[:raw_body]

    with true <- is_binary(body),
         [header_line | _] <- String.split(body, "\n", parts: 2),
         {:ok, %{"dsn" => dsn}} <- Jason.decode(header_line),
         %URI{userinfo: userinfo} when is_binary(userinfo) <- URI.parse(dsn) do
      userinfo |> String.split(":") |> hd()
    else
      _ -> nil
    end
  end

  defp read_payload(conn) do
    body =
      cond do
        is_binary(conn.assigns[:raw_body]) and conn.assigns[:raw_body] != "" ->
          conn.assigns[:raw_body]

        is_map(conn.body_params) and map_size(conn.body_params) > 0 and
            not Map.has_key?(conn.body_params, "_json") ->
          Jason.encode!(conn.body_params)

        true ->
          {:ok, raw, _conn} = Plug.Conn.read_body(conn, length: 20_000_000)
          raw
      end

    encoding = List.first(get_req_header(conn, "content-encoding"))
    Chronogame.Crashes.Envelope.gunzip_if_needed(body, encoding && String.downcase(encoding))
  end
end
