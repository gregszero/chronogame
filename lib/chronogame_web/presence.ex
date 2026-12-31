defmodule ChronogameWeb.Presence do
  @moduledoc """
  Tracks connected dashboard admins. Game clients are counted via recent ingest activity.
  """
  use Phoenix.Presence,
    otp_app: :chronogame,
    pubsub_server: Chronogame.PubSub
end
