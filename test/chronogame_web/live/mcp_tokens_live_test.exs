defmodule ChronogameWeb.MCPTokensLiveTest do
  use ChronogameWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  test "admin can open MCP token settings", %{conn: conn} do
    conn = log_in_admin(conn, Chronogame.AccountsFixtures.admin_fixture())
    {:ok, _lv, html} = live(conn, ~p"/admins/settings/mcp")
    assert html =~ "MCP tokens"
    assert html =~ "Create token"
  end
end
