defmodule ChronogameWeb.BodyReader do
  @moduledoc """
  Caches the raw request body so Sentry envelope endpoints can parse it
  after optional gzip/deflate decompression.
  """

  def read_body(conn, opts) do
    case conn.assigns[:raw_body] do
      body when is_binary(body) ->
        {:ok, body, conn}

      _ ->
        case Plug.Conn.read_body(conn, opts) do
          {:ok, body, conn} ->
            {:ok, body, Plug.Conn.assign(conn, :raw_body, body)}

          {:more, body, conn} ->
            {:more, body, Plug.Conn.assign(conn, :raw_body, body)}

          other ->
            other
        end
    end
  end
end
