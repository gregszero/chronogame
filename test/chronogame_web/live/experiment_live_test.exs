defmodule ChronogameWeb.ExperimentLiveTest do
  use ChronogameWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Chronogame.{Experiments, Games}

  setup %{conn: conn} do
    {:ok, game} =
      Games.create_game(%{name: "Loupe", slug: "loupe-exp-live", platforms: ["android"]})

    conn = log_in_admin(conn, Chronogame.AccountsFixtures.admin_fixture())
    %{conn: conn, game: game}
  end

  test "admin can create, start, and open results", %{conn: conn, game: game} do
    {:ok, lv, html} = live(conn, ~p"/dashboard/games/#{game.slug}/experiments")
    assert html =~ "New experiment"
    assert has_element?(lv, "#experiment-form")

    lv
    |> form("#experiment-form")
    |> render_submit(%{
      "experiment" => %{
        "name" => "Hint difficulty",
        "key" => "hint_difficulty",
        "primary_metrics" => "find_rate, completion_rate"
      },
      "variants" => %{
        "0" => %{
          "key" => "control",
          "name" => "Control",
          "weight" => "1",
          "params" => ~s({"hint_cooldown_seconds":30}),
          "is_control" => "true"
        },
        "1" => %{
          "key" => "generous",
          "name" => "Generous hints",
          "weight" => "1",
          "params" => ~s({"hint_cooldown_seconds":15}),
          "is_control" => "false"
        }
      }
    })

    experiment = Experiments.get_experiment_by_key(game.id, "hint_difficulty")
    assert experiment
    assert experiment.status == "draft"

    {:ok, show, show_html} =
      live(conn, ~p"/dashboard/games/#{game.slug}/experiments/#{experiment.id}")

    assert show_html =~ "Hint difficulty"
    assert has_element?(show, "#start-experiment")
    assert has_element?(show, "#metric-find_rate")
    assert show_html =~ "Errors"
    assert has_element?(show, "#metric-find_rate")

    show |> element("#start-experiment") |> render_click()
    started = Experiments.get_experiment!(game.id, experiment.id)
    assert started.status == "running"
  end

  test "results page can switch to intent-to-treat", %{conn: conn, game: game} do
    {:ok, experiment} = create_running(game)
    {:ok, _} = Experiments.assign_player(game, "itt-player", platform: "android")

    {:ok, lv, html} =
      live(conn, ~p"/dashboard/games/#{game.slug}/experiments/#{experiment.id}")

    assert html =~ "Exposed players"

    html =
      lv
      |> element("#population-form")
      |> render_change(%{"population" => "itt"})

    assert html =~ "Assigned players"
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
