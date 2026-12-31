defmodule ChronogameWeb.UserSocket do
  use Phoenix.Socket

  channel "dashboard:*", ChronogameWeb.DashboardChannel

  @impl true
  def connect(_params, socket, connect_info) do
    session = connect_info[:session] || %{}
    token = session["admin_token"]

    case token && Chronogame.Accounts.get_admin_by_session_token(token) do
      {admin, _} -> {:ok, assign(socket, :current_admin, admin)}
      _ -> :error
    end
  end

  @impl true
  def id(socket), do: "admins_socket:#{socket.assigns.current_admin.id}"
end
