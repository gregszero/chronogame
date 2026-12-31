defmodule ChronogameWeb.AdminAccessTest do
  use ChronogameWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "dashboard redirects anonymous users to login", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/admins/log-in"}}} = live(conn, ~p"/dashboard")
  end

  test "registration is not publicly available", %{conn: conn} do
    conn = get(conn, "/admins/register")
    assert conn.status in [404, 302]
  end

  test "live dashboard requires admin", %{conn: conn} do
    conn = get(conn, "/admin/dashboard")
    assert redirected_to(conn) == ~p"/admins/log-in"
  end

  test "oban dashboard requires admin", %{conn: conn} do
    conn = get(conn, "/admin/oban")
    assert redirected_to(conn) == ~p"/admins/log-in"
  end

  test "logged in admin can open overview", %{conn: conn} do
    conn = log_in_admin(conn, Chronogame.AccountsFixtures.admin_fixture())
    {:ok, _lv, html} = live(conn, ~p"/dashboard")
    assert html =~ "Overview"
  end
end
