defmodule Chronogame.EventIngestTest do
  use ChronogameWeb.ConnCase, async: false

  alias Chronogame.{Analytics, Games, Repo}

  setup do
    {:ok, game} = Games.create_game(%{name: "Loupe", slug: "loupe-test", platforms: ["android"]})
    key = hd(game.api_keys).raw_key
    %{game: game, key: key}
  end

  test "rejects missing api key", %{conn: conn} do
    conn = post(conn, ~p"/api/v1/events", %{events: [sample_event()]})
    assert json_response(conn, 401)["error"] == "unauthorized"
  end

  test "accepts a batch and is idempotent on event_id", %{conn: conn, key: key, game: game} do
    event = sample_event()

    conn1 =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/events", %{events: [event, sample_event()]})

    body = json_response(conn1, 202)
    assert body["accepted"] == 2
    assert body["duplicates"] == 0
    assert length(body["results"]) == 2
    assert Enum.all?(body["results"], &(&1["status"] == "accepted"))

    conn2 =
      build_conn()
      |> put_req_header("x-api-key", key)
      |> post(~p"/api/v1/events", %{events: [event]})

    dup = json_response(conn2, 202)
    assert dup["duplicates"] == 1
    assert hd(dup["results"])["status"] == "duplicate"
    assert hd(dup["results"])["index"] == 0

    %{rows: [[count]]} =
      Repo.query!("SELECT COUNT(*) FROM events WHERE game_id = $1", [uuid(game.id)])

    assert count == 2
  end

  test "accepts ISO8601 timestamps at second, milli, micro, and nano precision", %{
    conn: conn,
    key: key,
    game: game
  } do
    timestamps = [
      "2027-01-01T12:00:55Z",
      "2027-01-01T12:00:40.651Z",
      "2027-01-01T12:00:40.651000Z",
      "2027-01-01T12:00:40.651123456Z",
      "2027-01-01T13:00:55+01:00"
    ]

    events =
      Enum.map(timestamps, fn timestamp ->
        sample_event() |> Map.put("timestamp", timestamp)
      end)

    conn =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/events", %{events: events})

    body = json_response(conn, 202)
    assert body["accepted"] == 5
    assert body["rejected"] == 0
    assert Enum.all?(body["results"], &(&1["status"] == "accepted"))

    %{rows: [[count]]} =
      Repo.query!("SELECT COUNT(*) FROM events WHERE game_id = $1", [uuid(game.id)])

    assert count == 5
  end

  test "invalid timestamps are rejected per event and do not consume the event id", %{
    conn: conn,
    key: key,
    game: game
  } do
    event_id = Ecto.UUID.generate()
    bad = sample_event() |> Map.put("event_id", event_id) |> Map.put("timestamp", "not-a-date")

    rejected =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/events", %{events: [bad, sample_event()]})
      |> json_response(202)

    assert rejected["accepted"] == 1
    assert rejected["rejected"] == 1
    assert hd(rejected["results"])["status"] == "rejected"
    assert hd(rejected["results"])["reason"] == "invalid timestamp"

    retry =
      sample_event()
      |> Map.put("event_id", event_id)
      |> Map.put("timestamp", "2027-01-01T12:00:55Z")

    accepted =
      build_conn()
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/events", %{events: [retry]})
      |> json_response(202)

    assert accepted["accepted"] == 1
    assert hd(accepted["results"])["status"] == "accepted"

    %{rows: [[count]]} =
      Repo.query!(
        "SELECT COUNT(*) FROM events WHERE game_id = $1 AND event_id = $2",
        [uuid(game.id), uuid(event_id)]
      )

    assert count == 1
  end

  test "orphaned dedupe claims do not block a retry", %{conn: conn, key: key, game: game} do
    event = sample_event() |> Map.put("timestamp", "2027-01-01T12:00:55Z")
    {:ok, dumped_event} = Ecto.UUID.dump(event["event_id"])

    Repo.query!(
      """
      INSERT INTO ingested_event_ids (game_id, event_id, received_at)
      VALUES ($1::uuid, $2::uuid, $3)
      """,
      [uuid(game.id), dumped_event, DateTime.utc_now()]
    )

    conn =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/events", %{events: [event]})

    body = json_response(conn, 202)
    assert body["accepted"] == 1
    assert hd(body["results"])["status"] == "accepted"

    %{rows: [[count]]} =
      Repo.query!(
        "SELECT COUNT(*) FROM events WHERE game_id = $1 AND event_id = $2",
        [uuid(game.id), dumped_event]
      )

    assert count == 1
  end

  test "scopes events to the authenticated game", %{conn: conn, key: key} do
    {:ok, other} = Games.create_game(%{name: "Other", slug: "other-test", platforms: ["web"]})
    other_key = hd(other.api_keys).raw_key

    conn
    |> put_req_header("authorization", "Bearer #{key}")
    |> post(~p"/api/v1/events", %{events: [sample_event()]})

    events = Analytics.list_recent_events(game_id: other.id)
    assert events == []

    build_conn()
    |> put_req_header("authorization", "Bearer #{other_key}")
    |> post(~p"/api/v1/events", %{events: [sample_event()]})

    assert length(Analytics.list_recent_events(game_id: other.id)) == 1
  end

  defp sample_event do
    %{
      "event_id" => Ecto.UUID.generate(),
      "name" => "session_start",
      "schema_version" => 1,
      "install_id" => "install-#{System.unique_integer([:positive])}",
      "session_id" => "sess-1",
      "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "app_version" => "0.5.0",
      "platform" => "android",
      "payload" => %{"ok" => true}
    }
  end

  defp uuid(id) do
    {:ok, dumped} = Ecto.UUID.dump(id)
    dumped
  end
end
