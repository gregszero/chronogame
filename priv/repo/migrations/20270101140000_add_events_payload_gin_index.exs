defmodule Chronogame.Repo.Migrations.AddEventsPayloadGinIndex do
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    # jsonb_path_ops keeps the GIN index smaller for containment lookups.
    # Property equality (`payload ->> 'map' = 'harbor'`) still benefits from
    # the existing (game_id, name, time) btree plus this GIN index for
    # `@>` filters. Compressed chunks older than 1 month remain queryable;
    # Timescale decompresses matching segments as needed.
    execute("""
    CREATE INDEX IF NOT EXISTS events_payload_gin_index
    ON events
    USING GIN (payload jsonb_path_ops)
    """)

    execute("""
    CREATE INDEX IF NOT EXISTS events_payload_map_index
    ON events ((payload ->> 'map'))
    """)
  end

  def down do
    execute("DROP INDEX IF EXISTS events_payload_map_index")
    execute("DROP INDEX IF EXISTS events_payload_gin_index")
  end
end
