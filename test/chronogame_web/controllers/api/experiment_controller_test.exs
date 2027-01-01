defmodule ChronogameWeb.Api.ExperimentControllerTest do
  use ChronogameWeb.ConnCase, async: false

  alias Chronogame.{Experiments, Games}

  setup do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "loupe-exp-api", platforms: ["android"]})

    key = hd(game.api_keys).raw_key
    {:ok, experiment} = create_running(game)
    %{game: game, key: key, experiment: experiment}
  end

  test "requires an api key", %{conn: conn} do
    conn = get(conn, ~p"/api/v1/experiments?player_id=device-1")
    assert json_response(conn, 401)["error"] == "unauthorized"
  end

  test "requires player_id", %{conn: conn, key: key} do
    conn =
      conn
      |> put_req_header("x-api-key", key)
      |> get(~p"/api/v1/experiments")

    assert json_response(conn, 422)["error"] == "player_id is required"
  end

  test "returns sticky assignment with key, variant, params, and version", %{
    conn: conn,
    key: key
  } do
    conn =
      conn
      |> put_req_header("x-api-key", key)
      |> get(~p"/api/v1/experiments?player_id=device-1&platform=android&app_version=0.5.0")

    body = json_response(conn, 200)
    assert body["player_id"] == "device-1"
    assert body["opted_out"] == false
    [assignment] = body["experiments"]
    assert assignment["key"] == "hint_difficulty"
    assert assignment["variant"] in ["control", "generous"]
    assert is_map(assignment["params"])
    assert assignment["params"]["hint_cooldown_seconds"]
    assert assignment["assignment_version"] == 1

    again =
      build_conn()
      |> put_req_header("x-api-key", key)
      |> get(~p"/api/v1/experiments?player_id=device-1&platform=android&app_version=0.5.0")
      |> json_response(200)

    assert again["experiments"] == body["experiments"]
  end

  test "config folds in experiments when player_id is present", %{conn: conn, key: key} do
    bare =
      conn
      |> put_req_header("x-api-key", key)
      |> get(~p"/api/v1/config")
      |> json_response(200)

    refute Map.has_key?(bare, "experiments")
    assert bare["endpoints"]["experiments"] == "/api/v1/experiments"

    folded =
      build_conn()
      |> put_req_header("x-api-key", key)
      |> get(~p"/api/v1/config?player_id=device-2&platform=android")
      |> json_response(200)

    assert folded["experiments"]["player_id"] == "device-2"
    assert length(folded["experiments"]["experiments"]) == 1
  end

  test "accepts client experiment_exposure events", %{conn: conn, key: key, game: game} do
    assignment =
      build_conn()
      |> put_req_header("x-api-key", key)
      |> get(~p"/api/v1/experiments?player_id=device-3&platform=android")
      |> json_response(200)
      |> Map.fetch!("experiments")
      |> hd()

    event = %{
      "event_id" => Ecto.UUID.generate(),
      "name" => "experiment_exposure",
      "install_id" => "device-3",
      "session_id" => "s1",
      "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "platform" => "android",
      "payload" => %{
        "experiment_key" => assignment["key"],
        "variant_key" => assignment["variant"],
        "assignment_version" => assignment["assignment_version"]
      }
    }

    conn =
      conn
      |> put_req_header("x-api-key", key)
      |> post(~p"/api/v1/events", %{events: [event]})

    assert json_response(conn, 202)["accepted"] == 1

    experiment = Experiments.get_experiment_by_key(game.id, "hint_difficulty")
    results = Experiments.results(game.id, experiment.id)
    assert results.sample_size == 1
  end

  test "accepts client experiment_error events", %{conn: conn, key: key, game: game} do
    assignment =
      build_conn()
      |> put_req_header("x-api-key", key)
      |> get(~p"/api/v1/experiments?player_id=device-err&platform=android")
      |> json_response(200)
      |> Map.fetch!("experiments")
      |> hd()

    event = %{
      "event_id" => Ecto.UUID.generate(),
      "name" => "experiment_error",
      "install_id" => "device-err",
      "session_id" => "s1",
      "timestamp" => DateTime.utc_now() |> DateTime.to_iso8601(),
      "platform" => "android",
      "payload" => %{
        "experiment_key" => assignment["key"],
        "variant_key" => assignment["variant"],
        "assignment_version" => assignment["assignment_version"],
        "reason" => "invalid_param"
      }
    }

    conn =
      conn
      |> put_req_header("x-api-key", key)
      |> post(~p"/api/v1/events", %{events: [event]})

    assert json_response(conn, 202)["accepted"] == 1

    experiment = Experiments.get_experiment_by_key(game.id, "hint_difficulty")
    results = Experiments.results(game.id, experiment.id)
    assert results.error_count == 1
    variant = Enum.find(results.variants, &(&1.key == assignment["variant"]))
    assert variant.error_count == 1
  end

  defp create_running(game) do
    params = Experiments.loupe_hint_params()

    {:ok, experiment} =
      Experiments.create_experiment(
        game,
        %{"name" => "Hint difficulty", "key" => "hint_difficulty"},
        [
          %{
            "key" => "control",
            "name" => "Control",
            "weight" => 1,
            "params" => params["control"],
            "is_control" => true
          },
          %{
            "key" => "generous",
            "name" => "Generous",
            "weight" => 1,
            "params" => params["generous"],
            "is_control" => false
          }
        ]
      )

    Experiments.set_status(experiment, "running")
  end
end
