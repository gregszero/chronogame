defmodule ChronogameWeb.AdminLive.LoginTest do
  use ChronogameWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Chronogame.AccountsFixtures

  describe "login page" do
    test "renders login page without public sign up", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/admins/log-in")

      assert html =~ "Admin sign in"
      refute html =~ "Sign up"
      refute html =~ "Register"
    end
  end

  describe "admin login - password" do
    test "redirects if admin logs in with valid credentials", %{conn: conn} do
      admin = admin_fixture() |> set_password()

      {:ok, lv, _html} = live(conn, ~p"/admins/log-in")

      form =
        form(lv, "#login_form_password",
          admin: %{email: admin.email, password: valid_admin_password(), remember_me: true}
        )

      conn = submit_form(form, conn)

      assert redirected_to(conn) == ~p"/dashboard"
    end

    test "redirects to login page with a flash error if credentials are invalid", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/admins/log-in")

      form =
        form(lv, "#login_form_password",
          admin: %{email: "test@email.com", password: "123456789012"}
        )

      render_submit(form)
      conn = follow_trigger_action(form, conn)
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Invalid email or password"
      assert redirected_to(conn) == ~p"/admins/log-in"
    end
  end
end
