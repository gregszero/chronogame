defmodule ChronogameWeb.Plugs.MaybeGunzip do
  @moduledoc false
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    encoding =
      conn
      |> get_req_header("content-encoding")
      |> List.first()
      |> case do
        nil -> nil
        value -> String.downcase(value)
      end

    if encoding in ["gzip", "x-gzip"] do
      {:ok, body, conn} = read_full_body(conn, "")

      case :zlib.gunzip(body) do
        decompressed when is_binary(decompressed) ->
          conn
          |> assign(:raw_body, decompressed)
          |> delete_req_header("content-encoding")

        _ ->
          conn
          |> send_resp(400, "invalid gzip body")
          |> halt()
      end
    else
      conn
    end
  rescue
    _ ->
      conn
      |> send_resp(400, "invalid gzip body")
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
