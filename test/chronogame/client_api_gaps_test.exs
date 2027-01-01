defmodule Chronogame.ClientApiGapsTest do
  use ChronogameWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Chronogame.{Analytics, Feedback, Games, Players, Storage}

  setup do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "loupe-gaps", platforms: ["android", "web"]})

    key = hd(game.api_keys).raw_key
    %{game: game, key: key}
  end

  test "feedback is stored when the player opted out of analytics", %{
    conn: conn,
    key: key,
    game: game
  } do
    {:ok, _} = Players.set_opt_out(game.id, "opted-install", true)

    conn =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/feedback", %{
        "install_id" => "opted-install",
        "rating" => 5,
        "text" => "still want to send this"
      })

    body = json_response(conn, 201)
    assert body["id"]
    assert [%{body: "still want to send this"}] = Feedback.list(game.id)

    event = sample_event("opted-install")

    events_conn =
      build_conn()
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/events", %{events: [event]})

    result = json_response(events_conn, 202)
    assert result["opted_out"] == 1
    assert hd(result["results"])["status"] == "opted_out"
  end

  test "batch ingest returns per-event accepted and rejected results", %{conn: conn, key: key} do
    good = sample_event("batch-install")
    bad = Map.delete(good, "name") |> Map.put("event_id", Ecto.UUID.generate())

    conn =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/events", %{events: [good, bad]})

    body = json_response(conn, 202)
    assert body["accepted"] == 1
    assert body["rejected"] == 1
    assert Enum.at(body["results"], 0)["status"] == "accepted"
    assert Enum.at(body["results"], 0)["index"] == 0
    rejected = Enum.at(body["results"], 1)
    assert rejected["status"] == "rejected"
    assert rejected["index"] == 1
    assert rejected["reason"] == "missing name"
  end

  test "feedback accepts map_id and falls back to context", %{conn: conn, key: key, game: game} do
    conn
    |> put_req_header("authorization", "Bearer #{key}")
    |> post(~p"/api/v1/feedback", %{
      "install_id" => "map-a",
      "text" => "harbor",
      "map_id" => "harbor"
    })
    |> json_response(201)

    build_conn()
    |> put_req_header("authorization", "Bearer #{key}")
    |> post(~p"/api/v1/feedback", %{
      "install_id" => "map-b",
      "text" => "from context",
      "context" => %{"map" => "docks"}
    })
    |> json_response(201)

    maps = Feedback.list(game.id) |> Enum.map(& &1.map_id) |> Enum.sort()
    assert maps == ["docks", "harbor"]
    assert Feedback.list(game.id, map_id: "harbor") |> length() == 1
  end

  test "screenshot upload works on local storage and is served to admins only", %{
    conn: conn,
    key: key
  } do
    upload_conn =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/feedback/uploads", %{
        "filename" => "shot.png",
        "content_type" => "image/png"
      })

    upload = json_response(upload_conn, 200)
    assert upload["url"]
    assert upload["key"]
    assert upload["max_bytes"] == Storage.max_upload_bytes()

    png = <<137, 80, 78, 71, 13, 10, 26, 10>>

    put_conn =
      build_conn()
      |> put_req_header("content-type", "image/png")
      |> put(upload["url"], png)

    assert put_conn.status == 200
    assert {:ok, ^png} = Storage.get(upload["key"])

    anon = get(build_conn(), "/dashboard/files/#{upload["key"]}")
    assert redirected_to(anon) == ~p"/admins/log-in"

    admin_conn =
      build_conn()
      |> log_in_admin(Chronogame.AccountsFixtures.admin_fixture())
      |> get("/dashboard/files/#{upload["key"]}")

    assert admin_conn.status == 200
    assert admin_conn.resp_body == png
  end

  test "oversized local uploads are rejected", %{conn: conn, key: key} do
    original = Application.get_env(:chronogame, Storage)

    on_exit(fn -> Application.put_env(:chronogame, Storage, original) end)

    Application.put_env(
      :chronogame,
      Storage,
      Keyword.put(original, :max_upload_bytes, 8)
    )

    upload =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/feedback/uploads", %{"filename" => "shot.png"})
      |> json_response(200)

    put_conn =
      build_conn()
      |> put_req_header("content-type", "image/png")
      |> put(upload["url"], "0123456789abcdef")

    assert json_response(put_conn, 413)["error"] =~ "size cap"
  end

  test "GET /api/v1/config returns the sentry dsn for the authenticated game", %{
    conn: conn,
    key: key,
    game: game
  } do
    conn =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> get(~p"/api/v1/config")

    body = json_response(conn, 200)
    assert body["slug"] == game.slug
    assert body["sentry_dsn"] =~ game.sentry_public_key
    assert body["sentry_dsn"] =~ "/#{game.sentry_project_id}"
    assert body["endpoints"]["events"] == "/api/v1/events"
  end

  test "CORS echoes an allowlisted origin and rejects others", %{conn: conn, key: key, game: game} do
    {:ok, game} =
      Games.update_game(game, %{cors_origins: ["https://www.crazygames.com"]})

    denied =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> put_req_header("origin", "https://evil.example")
      |> post(~p"/api/v1/events", %{events: [sample_event("cors-deny")]})

    assert json_response(denied, 403)["error"] == "origin not allowed"

    allowed =
      build_conn()
      |> put_req_header("authorization", "Bearer #{key}")
      |> put_req_header("origin", "https://www.crazygames.com")
      |> post(~p"/api/v1/events", %{events: [sample_event("cors-allow")]})

    assert json_response(allowed, 202)["accepted"] == 1

    assert get_resp_header(allowed, "access-control-allow-origin") == [
             "https://www.crazygames.com"
           ]

    native =
      build_conn()
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/events", %{events: [sample_event("cors-native")]})

    assert json_response(native, 202)["accepted"] == 1
    assert get_resp_header(native, "access-control-allow-origin") == []

    preflight =
      build_conn()
      |> put_req_header("origin", "https://www.crazygames.com")
      |> put_req_header("access-control-request-method", "POST")
      |> options(~p"/api/v1/events")

    assert preflight.status == 204

    assert get_resp_header(preflight, "access-control-allow-origin") == [
             "https://www.crazygames.com"
           ]

    _ = game
  end

  test "unknown events are stored and flagged unless strict mode is on", %{
    conn: conn,
    key: key,
    game: game
  } do
    {:ok, _} = Games.upsert_event_schema(game, %{name: "clue_found", required_props: ["clue"]})

    unknown = sample_event("schema-unknown") |> Map.put("name", "not_registered")

    flagged =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/events", %{events: [unknown]})
      |> json_response(202)

    assert flagged["accepted"] == 1
    [stored] = Analytics.list_recent_events(game_id: game.id, name: "not_registered")
    assert stored.schema_flag == "unknown"

    missing =
      sample_event("schema-missing")
      |> Map.put("name", "clue_found")
      |> Map.put("payload", %{})

    rejected =
      build_conn()
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/events", %{events: [missing]})
      |> json_response(202)

    assert rejected["rejected"] == 1
    assert hd(rejected["results"])["reason"] =~ "missing required props"

    {:ok, _} = Games.update_game(game, %{strict_event_schema: true})

    strict =
      build_conn()
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/events", %{
        events: [sample_event("schema-strict") |> Map.put("name", "still_unknown")]
      })
      |> json_response(202)

    assert strict["accepted"] == 0
    assert strict["rejected"] == 1
    assert hd(strict["results"])["reason"] == "unknown event"
  end

  test "dashboard feedback can filter by map and settings can save origins", %{game: game} do
    {:ok, _} =
      Feedback.create(game, %{
        "install_id" => "dash-1",
        "text" => "one",
        "map_id" => "harbor"
      })

    {:ok, _} =
      Feedback.create(game, %{
        "install_id" => "dash-2",
        "text" => "two",
        "map_id" => "docks"
      })

    conn =
      build_conn()
      |> log_in_admin(Chronogame.AccountsFixtures.admin_fixture())

    {:ok, lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/feedback")
    assert html =~ "harbor"
    assert html =~ "docks"

    html = lv |> element("#feedback-filter") |> render_change(%{"map_id" => "harbor"})
    assert html =~ "one"
    refute html =~ ">two<"

    {:ok, settings, settings_html} = live(conn, ~p"/dashboard/games/#{game.slug}/settings")
    assert settings_html =~ "Allowed CORS origins"

    settings
    |> form("#client-settings-form", %{
      "game" => %{
        "cors_origins" => "https://www.crazygames.com",
        "strict_event_schema" => "true"
      }
    })
    |> render_submit()

    updated = Games.get_game!(game.id)
    assert updated.cors_origins == ["https://www.crazygames.com"]
    assert updated.strict_event_schema
  end

  test "CORS wildcards match subdomains and any port, and reject unsafe patterns", %{
    conn: conn,
    key: key,
    game: game
  } do
    {:ok, game} =
      Games.update_game(game, %{
        cors_origins: [
          "https://*.game-files.crazygames.com",
          "http://localhost:*"
        ]
      })

    assert Games.origin_allowed?(game, "https://foo.game-files.crazygames.com")
    assert Games.origin_allowed?(game, "https://a.b.game-files.crazygames.com")
    assert Games.origin_allowed?(game, "http://localhost:4000")
    assert Games.origin_allowed?(game, "http://localhost:5173")
    refute Games.origin_allowed?(game, "https://game-files.crazygames.com")
    refute Games.origin_allowed?(game, "https://evilgame-files.crazygames.com")
    refute Games.origin_allowed?(game, "http://foo.game-files.crazygames.com")
    refute Games.origin_allowed?(game, "https://localhost:4000")
    refute Games.origin_allowed?(game, "http://127.0.0.1:4000")

    allowed =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> put_req_header("origin", "https://cdn.game-files.crazygames.com")
      |> post(~p"/api/v1/events", %{events: [sample_event("cors-wild")]})

    assert json_response(allowed, 202)["accepted"] == 1

    assert get_resp_header(allowed, "access-control-allow-origin") == [
             "https://cdn.game-files.crazygames.com"
           ]

    {:error, changeset} =
      Games.update_game(game, %{cors_origins: ["https://foo.*.crazygames.com"]})

    assert changeset.errors[:cors_origins]

    {:error, changeset} = Games.update_game(game, %{cors_origins: ["https://*crazygames.com"]})
    assert changeset.errors[:cors_origins]

    {:ok, updated} =
      Games.update_game(game, %{cors_origins: ["https://game-files.crazygames.com:*"]})

    assert Games.origin_allowed?(updated, "https://game-files.crazygames.com:8443")
    refute Games.origin_allowed?(updated, "http://game-files.crazygames.com:8443")
  end

  defp sample_event(install_id) do
    %{
      "event_id" => Ecto.UUID.generate(),
      "name" => "session_start",
      "schema_version" => 1,
      "install_id" => install_id,
      "session_id" => "sess-1",
      "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "app_version" => "0.5.0",
      "platform" => "android",
      "payload" => %{"ok" => true}
    }
  end
end
