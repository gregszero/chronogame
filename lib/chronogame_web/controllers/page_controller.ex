defmodule ChronogameWeb.PageController do
  use ChronogameWeb, :controller

  def home(conn, _params) do
    if conn.assigns[:current_scope] && conn.assigns.current_scope.admin do
      redirect(conn, to: ~p"/dashboard")
    else
      redirect(conn, to: ~p"/admins/log-in")
    end
  end
end
