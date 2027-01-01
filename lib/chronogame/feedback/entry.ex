defmodule Chronogame.Feedback.Entry do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @kinds ~w(feedback bug idea rating)
  @feedback_statuses ~w(new triaged planned fixed wontfix)
  @bug_statuses ~w(new confirmed in_progress fixed wontfix duplicate)
  @idea_statuses ~w(new under_review planned shipped declined)
  @rating_statuses ~w(new triaged planned fixed wontfix)
  @severities ~w(low medium high critical)

  schema "feedback_entries" do
    field :install_id, :string
    field :rating, :integer
    field :body, :string
    field :screenshot_key, :string
    field :app_version, :string
    field :build, :string
    field :map_id, :string
    field :context, :map, default: %{}
    field :kind, :string, default: "feedback"
    field :status, :string, default: "new"
    field :tags, {:array, :string}, default: []
    field :admin_note, :string
    field :read_at, :utc_datetime
    field :session_id, :string
    field :attempt_id, :string
    field :platform, :string
    field :severity, :string
    field :steps, :string
    field :expected, :string
    field :actual, :string
    field :plus_one_count, :integer, default: 0

    belongs_to :game, Chronogame.Games.Game
    belongs_to :player, Chronogame.Players.Player
    belongs_to :crash_issue, Chronogame.Crashes.Issue
    belongs_to :merged_into, Chronogame.Feedback.Entry

    timestamps(type: :utc_datetime)
  end

  def kinds, do: @kinds
  def severities, do: @severities

  def statuses_for("bug"), do: @bug_statuses
  def statuses_for("idea"), do: @idea_statuses
  def statuses_for("rating"), do: @rating_statuses
  def statuses_for(_), do: @feedback_statuses

  def default_status(_kind), do: "new"

  def changeset(entry, attrs) do
    entry
    |> cast(attrs, [
      :game_id,
      :player_id,
      :install_id,
      :rating,
      :body,
      :screenshot_key,
      :app_version,
      :build,
      :map_id,
      :context,
      :kind,
      :status,
      :tags,
      :admin_note,
      :read_at,
      :session_id,
      :attempt_id,
      :platform,
      :severity,
      :steps,
      :expected,
      :actual,
      :crash_issue_id,
      :merged_into_id,
      :plus_one_count
    ])
    |> validate_required([:game_id])
    |> validate_inclusion(:kind, @kinds)
    |> validate_status()
    |> validate_number(:rating, greater_than_or_equal_to: 1, less_than_or_equal_to: 5)
    |> validate_length(:body, max: 8_000)
    |> validate_length(:map_id, max: 120)
    |> validate_length(:session_id, max: 120)
    |> validate_length(:attempt_id, max: 120)
    |> validate_length(:platform, max: 40)
    |> validate_length(:admin_note, max: 8_000)
    |> validate_length(:steps, max: 8_000)
    |> validate_length(:expected, max: 4_000)
    |> validate_length(:actual, max: 4_000)
    |> validate_severity()
    |> validate_tags()
    |> foreign_key_constraint(:crash_issue_id)
    |> foreign_key_constraint(:merged_into_id)
  end

  def triage_changeset(entry, attrs) do
    entry
    |> cast(attrs, [
      :status,
      :tags,
      :admin_note,
      :severity,
      :crash_issue_id,
      :kind,
      :merged_into_id,
      :plus_one_count,
      :read_at
    ])
    |> validate_inclusion(:kind, @kinds)
    |> validate_status()
    |> validate_severity()
    |> validate_tags()
    |> validate_length(:admin_note, max: 8_000)
    |> foreign_key_constraint(:crash_issue_id)
    |> foreign_key_constraint(:merged_into_id)
  end

  defp validate_status(changeset) do
    kind = get_field(changeset, :kind) || "feedback"
    validate_inclusion(changeset, :status, statuses_for(kind))
  end

  defp validate_severity(changeset) do
    case get_field(changeset, :severity) do
      nil -> changeset
      "" -> put_change(changeset, :severity, nil)
      _ -> validate_inclusion(changeset, :severity, @severities)
    end
  end

  defp validate_tags(changeset) do
    tags =
      changeset
      |> get_field(:tags)
      |> List.wrap()
      |> Enum.map(&normalize_tag/1)
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.uniq()
      |> Enum.take(20)

    put_change(changeset, :tags, tags)
  end

  defp normalize_tag(tag) when is_binary(tag) do
    tag
    |> String.trim()
    |> String.downcase()
    |> String.slice(0, 40)
  end

  defp normalize_tag(_), do: nil
end
