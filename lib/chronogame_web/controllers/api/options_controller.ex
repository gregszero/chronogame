defmodule ChronogameWeb.Api.OptionsController do
  use ChronogameWeb, :controller

  def ok(conn, _params) do
    send_resp(conn, 204, "")
  end
end
