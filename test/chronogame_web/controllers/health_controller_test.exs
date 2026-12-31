defmodule ChronogameWeb.HealthControllerTest do
  use ChronogameWeb.ConnCase, async: true

  test "GET /health", %{conn: conn} do
    conn = get(conn, "/health")
    assert json_response(conn, 200) == %{"status" => "ok"}
  end

  test "GET /up", %{conn: conn} do
    conn = get(conn, "/up")
    assert json_response(conn, 200) == %{"status" => "ok"}
  end
end
