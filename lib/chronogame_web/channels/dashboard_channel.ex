defmodule ChronogameWeb.DashboardChannel do
  use ChronogameWeb, :channel

  alias ChronogameWeb.Presence

  @impl true
  def join("dashboard:" <> scope, _payload, socket) do
    send(self(), :after_join)
    {:ok, assign(socket, :scope, scope)}
  end

  @impl true
  def handle_info(:after_join, socket) do
    {:ok, _} =
      Presence.track(socket, socket.assigns.current_admin.id, %{
        email: socket.assigns.current_admin.email,
        online_at: System.system_time(:second)
      })

    push(socket, "presence_state", Presence.list(socket))
    {:noreply, socket}
  end

  def handle_info(_msg, socket), do: {:noreply, socket}
end
