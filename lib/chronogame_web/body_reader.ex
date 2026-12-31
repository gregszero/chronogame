defmodule ChronogameWeb.BodyReader do
  @moduledoc """
  Caches the raw request body so Sentry envelope endpoints can parse it
  after optional gzip decompression.
  """

  def read_body(conn, opts) do
    case conn.assigns[:raw_body] do
      body when is_binary(body) ->
        {:ok, body, conn}

      _ ->
        {:ok, body, conn} = Plug.Conn.read_body(conn, opts)
        {:ok, body, Plug.Conn.assign(conn, :raw_body, body)}
    end
  end
end
