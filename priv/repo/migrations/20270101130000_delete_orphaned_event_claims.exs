defmodule Chronogame.Repo.Migrations.DeleteOrphanedEventClaims do
  use Ecto.Migration

  def up do
    # Claims left behind when ingest crashed after writing ingested_event_ids
    # but before inserting the events row. Opted-out events also have no row;
    # retries of those ids are re-evaluated and remain opted out.
    execute("""
    DELETE FROM ingested_event_ids AS claimed
    WHERE NOT EXISTS (
      SELECT 1
      FROM events
      WHERE events.game_id = claimed.game_id
        AND events.event_id = claimed.event_id
    )
    """)
  end

  def down do
    :ok
  end
end
