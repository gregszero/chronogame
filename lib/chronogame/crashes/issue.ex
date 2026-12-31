defmodule Chronogame.Crashes.Issue do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  @statuses ~w(unresolved resolved ignored)

  schema "crash_issues" do
    field :fingerprint, :string
    field :title, :string
    field :exception_type, :string
    field :culprit, :string
    field :status, :string, default: "unresolved"
    field :event_count, :integer, default: 0
    field :user_count, :integer, default: 0
    field :first_seen_at, :utc_datetime_usec
    field :last_seen_at, :utc_datetime_usec
    field :last_release, :string
    field :last_platform, :string

    belongs_to :game, Chronogame.Games.Game
    has_many :events, Chronogame.Crashes.CrashEvent

    timestamps(type: :utc_datetime)
  end

  def changeset(issue, attrs) do
    issue
    |> cast(attrs, [
      :game_id,
      :fingerprint,
      :title,
      :exception_type,
      :culprit,
      :status,
      :event_count,
      :user_count,
      :first_seen_at,
      :last_seen_at,
      :last_release,
      :last_platform
    ])
    |> validate_required([:game_id, :fingerprint, :title, :first_seen_at, :last_seen_at])
    |> validate_inclusion(:status, @statuses)
    |> unique_constraint([:game_id, :fingerprint])
  end
end
