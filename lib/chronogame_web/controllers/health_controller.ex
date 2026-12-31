defmodule ChronogameWeb.HealthController do
  use ChronogameWeb, :controller

  def show(conn, _params) do
    json(conn, %{status: "ok"})
  end
end
