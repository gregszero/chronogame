defmodule ChronogameWeb.PageControllerTest do
  use ChronogameWeb.ConnCase

  test "GET / redirects anonymous users to login", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert redirected_to(conn) == ~p"/admins/log-in"
  end
end
