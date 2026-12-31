defmodule ChronogameWeb.Plugs.LoginRateLimit do
  @moduledoc false
  import Plug.Conn

  def init(opts), do: opts

  def call(%{method: "POST", request_path: "/admins/log-in"} = conn, _opts) do
    ip = conn.remote_ip |> :inet.ntoa() |> to_string()

    {limit, window} = Application.get_env(:chronogame, :login_rate_limit, {10, 60_000})

    case Chronogame.RateLimit.hit("login:#{ip}", limit, window) do
      :ok ->
        conn

      {:error, :rate_limited} ->
        conn
        |> put_resp_content_type("text/plain")
        |> send_resp(429, "Too many login attempts. Try again in a minute.")
        |> halt()
    end
  end

  def call(conn, _opts), do: conn
end
