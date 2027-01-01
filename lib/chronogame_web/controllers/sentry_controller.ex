defmodule ChronogameWeb.SentryController do
  use ChronogameWeb, :controller

  alias Chronogame.Crashes
  alias Chronogame.Games

  @max_body 20_000_000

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
    with {:ok, body, conn} <- read_payload(conn, mode),
         {:ok, public_key} <- fetch_public_key(conn, body),
         %{} = game <- Games.get_game_by_sentry(project_id, public_key) do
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

      {:error, :empty_envelope} ->
        conn |> put_status(:bad_request) |> json(%{error: "empty envelope"})

      {:error, :invalid_encoding} ->
        conn |> put_status(:bad_request) |> json(%{error: "invalid content encoding"})

      nil ->
        conn |> put_status(:forbidden) |> json(%{error: "unknown project or key"})

      {:error, reason} ->
        conn |> put_status(:bad_request) |> json(%{error: inspect(reason)})
    end
  end

  defp fetch_public_key(conn, body) do
    key =
      query_key(conn) ||
        header_key(conn) ||
        dsn_key_from_body(body)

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

  defp dsn_key_from_body(body) when is_binary(body) do
    with [header_line | _] <- String.split(body, "\n", parts: 2),
         {:ok, %{"dsn" => dsn}} <- Jason.decode(header_line),
         %URI{userinfo: userinfo} when is_binary(userinfo) <- URI.parse(dsn) do
      userinfo |> String.split(":") |> hd()
    else
      _ -> nil
    end
  end

  defp dsn_key_from_body(_), do: nil

  defp read_payload(conn, mode) do
    with {:ok, raw, conn} <- read_raw_body(conn),
         {:ok, body} <- decode_body(raw, content_encoding(conn)),
         {:ok, body} <- maybe_store_fallback(conn, body, mode) do
      if body == "" do
        {:error, :empty_envelope}
      else
        {:ok, body, conn}
      end
    end
  end

  defp maybe_store_fallback(conn, body, :store) do
    case Jason.decode(body) do
      {:ok, event} when is_map(event) ->
        {:ok, body}

      _ ->
        params = conn.body_params

        if fetched_map?(params) and map_size(params) > 0 do
          {:ok,
           params
           |> Map.drop(["sentry_key", "sentry_version", "sentry_client"])
           |> Jason.encode!()}
        else
          {:ok, body}
        end
    end
  end

  defp maybe_store_fallback(_conn, body, _mode), do: {:ok, body}

  defp fetched_map?(params) when is_map(params) and not is_struct(params), do: true
  defp fetched_map?(_), do: false

  defp read_raw_body(conn) do
    case conn.assigns[:raw_body] do
      body when is_binary(body) ->
        {:ok, body, conn}

      _ ->
        read_full_body(conn, "")
    end
  end

  defp read_full_body(conn, acc) do
    case Plug.Conn.read_body(conn, length: @max_body, read_length: @max_body) do
      {:ok, body, conn} -> {:ok, acc <> body, conn}
      {:more, body, conn} -> read_full_body(conn, acc <> body)
      {:error, reason} -> {:error, reason}
    end
  end

  defp content_encoding(conn) do
    case List.first(get_req_header(conn, "content-encoding")) do
      nil -> nil
      value -> value |> String.downcase() |> String.trim()
    end
  end

  defp decode_body(body, encoding) when encoding in [nil, "", "identity"], do: {:ok, body}

  defp decode_body(body, encoding) when encoding in ["gzip", "x-gzip"] do
    case Crashes.Envelope.gunzip_if_needed(body, encoding) do
      {:ok, decoded} -> {:ok, decoded}
      {:error, _} -> {:error, :invalid_encoding}
    end
  end

  defp decode_body(body, "deflate") do
    Crashes.Envelope.inflate_if_needed(body)
  end

  defp decode_body(_body, _encoding), do: {:error, :invalid_encoding}
end
