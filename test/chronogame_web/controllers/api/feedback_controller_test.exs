defmodule ChronogameWeb.Api.FeedbackControllerTest do
  use ChronogameWeb.ConnCase, async: false

  alias Chronogame.{Feedback, Games}

  setup do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "feedback-api", platforms: ["android"]})

    %{game: game, key: hd(game.api_keys).raw_key}
  end

  test "accepts optional kind, session_id, attempt_id, and bug fields", %{
    conn: conn,
    key: key,
    game: game
  } do
    conn =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/feedback", %{
        "install_id" => "api-install",
        "kind" => "bug",
        "text" => "freeze",
        "session_id" => "sess-api",
        "attempt_id" => "att-api",
        "map_id" => "harbor",
        "severity" => "critical",
        "steps" => "open shop",
        "expected" => "shop opens",
        "actual" => "freeze"
      })

    body = json_response(conn, 201)
    assert body["kind"] == "bug"
    assert body["session_id"] == "sess-api"
    assert body["attempt_id"] == "att-api"

    [entry] = Feedback.list(game.id, kind: "bug")
    assert entry.severity == "critical"
    assert entry.steps == "open shop"
  end

  test "defaults kind to feedback", %{conn: conn, key: key} do
    body =
      conn
      |> put_req_header("authorization", "Bearer #{key}")
      |> post(~p"/api/v1/feedback", %{"install_id" => "plain", "text" => "nice"})
      |> json_response(201)

    assert body["kind"] == "feedback"
  end
end
