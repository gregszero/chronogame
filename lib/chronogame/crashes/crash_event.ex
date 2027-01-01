defmodule Chronogame.Crashes.CrashEvent do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "crash_events" do
    field :event_id, :string
    field :session_id, :string
    field :attempt_id, :string
    field :session_link_source, :string
    field :release, :string
    field :platform, :string
    field :level, :string
    field :message, :string
    field :payload, :map, default: %{}
    field :attachments, {:array, :map}, default: []
    field :occurred_at, :utc_datetime_usec
    field :received_at, :utc_datetime_usec

    belongs_to :game, Chronogame.Games.Game
    belongs_to :issue, Chronogame.Crashes.Issue
    belongs_to :player, Chronogame.Players.Player

    timestamps(type: :utc_datetime)
  end

  def changeset(event, attrs) do
    event
    |> cast(attrs, [
      :game_id,
      :issue_id,
      :player_id,
      :event_id,
      :session_id,
      :attempt_id,
      :session_link_source,
      :release,
      :platform,
      :level,
      :message,
      :payload,
      :attachments,
      :occurred_at,
      :received_at
    ])
    |> validate_required([:game_id, :issue_id, :event_id, :occurred_at, :received_at])
    |> unique_constraint([:game_id, :event_id])
  end
end
