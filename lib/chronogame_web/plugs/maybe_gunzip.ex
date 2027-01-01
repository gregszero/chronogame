defmodule ChronogameWeb.Plugs.MaybeGunzip do
  @moduledoc false
  import Plug.Conn

  alias Chronogame.Crashes.Envelope

  def init(opts), do: opts

  def call(conn, _opts) do
    encoding =
      conn
      |> get_req_header("content-encoding")
      |> List.first()
      |> case do
        nil -> nil
        value -> value |> String.downcase() |> String.trim()
      end

    cond do
      encoding in ["gzip", "x-gzip"] ->
        decompress(conn, fn body -> Envelope.gunzip_if_needed(body, encoding) end)

      encoding == "deflate" ->
        decompress(conn, &Envelope.inflate_if_needed/1)

      true ->
        conn
    end
  end

  defp decompress(conn, decoder) do
    {:ok, body, conn} = read_full_body(conn, "")

    case decoder.(body) do
      {:ok, decompressed} when is_binary(decompressed) ->
        conn
        |> assign(:raw_body, decompressed)
        |> delete_req_header("content-encoding")

      _ ->
        conn
        |> send_resp(400, "invalid compressed body")
        |> halt()
    end
  rescue
    _ ->
      conn
      |> send_resp(400, "invalid compressed body")
      |> halt()
  end

  defp read_full_body(conn, acc) do
    case read_body(conn, length: 20_000_000) do
      {:ok, body, conn} -> {:ok, acc <> body, conn}
      {:more, body, conn} -> read_full_body(conn, acc <> body)
      {:error, reason} -> raise "failed to read body: #{inspect(reason)}"
    end
  end
end
