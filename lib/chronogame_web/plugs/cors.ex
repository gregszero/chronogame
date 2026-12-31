defmodule ChronogameWeb.Plugs.Cors do
  @moduledoc false
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    conn =
      conn
      |> put_resp_header("access-control-allow-origin", "*")
      |> put_resp_header(
        "access-control-allow-headers",
        "content-type,x-sentry-auth,x-api-key,authorization,content-encoding"
      )
      |> put_resp_header("access-control-allow-methods", "GET,POST,PUT,OPTIONS")

    if conn.method == "OPTIONS" do
      conn |> send_resp(204, "") |> halt()
    else
      conn
    end
  end
end
