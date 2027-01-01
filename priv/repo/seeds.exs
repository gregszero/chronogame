# Seeds for local dashboard demo data.
#
#     mix ecto.seed
#     mix setup

alias Chronogame.{Accounts, Analytics, Crashes, Feedback, Games, Repo}
alias Chronogame.Analytics.{FirstSeen, RetentionSimulator}

prod? = System.get_env("MIX_ENV") == "prod"

admin_email =
  System.get_env("ADMIN_EMAIL") || System.get_env("CHRONOGAME_ADMIN_EMAIL") ||
    if(prod?, do: nil, else: "admin@chronogame.local")

admin_password =
  System.get_env("ADMIN_PASSWORD") || System.get_env("CHRONOGAME_ADMIN_PASSWORD") ||
    if(prod?, do: nil, else: "chronogame-admin-pass")

cond do
  is_nil(admin_email) or is_nil(admin_password) ->
    IO.puts("Skipping admin seed; ADMIN_EMAIL/ADMIN_PASSWORD are unset")

  Accounts.get_admin_by_email(admin_email) ->
    IO.puts("Admin #{admin_email} already exists")

  true ->
    {:ok, _admin} = Accounts.create_admin_with_password(admin_email, admin_password)
    IO.puts("Created admin #{admin_email}")
end

if prod? do
  IO.puts("Production seeds stop after the admin user; demo data is not loaded")
  System.halt(0)
end

defmodule Seeds do
  def ensure_game(name, slug, platforms) do
    case Games.get_game_by_slug(slug) do
      nil ->
        {:ok, game} = Games.create_game(%{name: name, slug: slug, platforms: platforms})
        key = hd(game.api_keys)
        IO.puts("Created game #{slug} api_key=#{key.raw_key}")
        {game, key.raw_key}

      game ->
        {game, nil}
    end
  end

  def seed_game(game, flavor) do
    now = DateTime.utc_now()
    platforms = game.platforms
    event_names = flavor.events

    players =
      for i <- 1..24 do
        install = "#{game.slug}-install-#{String.pad_leading(Integer.to_string(i), 3, "0")}"
        profile = device_profile(i, platforms)
        {install, profile}
      end

    events =
      for day <- 6..0//-1, _n <- 1..18 do
        {install, profile} = Enum.random(players)
        session = "#{install}-s#{Enum.random(1..4)}"
        ts = DateTime.add(now, -day * 86_400 - Enum.random(0..3_600), :second)
        name = Enum.random(event_names)

        %{
          "event_id" => Ecto.UUID.generate(),
          "name" => name,
          "schema_version" => 1,
          "install_id" => install,
          "player_id" => install,
          "session_id" => session,
          "timestamp" => DateTime.to_iso8601(ts),
          "app_version" => version_for_day(flavor.versions, day),
          "content_version" => profile.content_version,
          "platform" => profile.platform,
          "device_tier" => profile.device_tier,
          "device_model" => profile.device_model,
          "device_type" => profile.device_type,
          "os_name" => profile.os_name,
          "os_version" => profile.os_version,
          "locale" => Enum.random(["en-US", "pt-BR", "ja-JP", "de-DE"]),
          "entitlements" => %{"full_game" => Enum.random([true, false])},
          "payload" => seed_payload(name, flavor)
        }
      end

    events
    |> Enum.chunk_every(50)
    |> Enum.each(fn batch ->
      {:ok, _} = Analytics.ingest_batch(game, %{"events" => batch})
    end)

    for {install, profile} <- Enum.take(players, 6) do
      {:ok, _} =
        Crashes.ingest_event(game, crash_payload(game, install, flavor, profile), [], %{})
    end

    # Repeat one crash so issue counts look real
    {install, profile} = hd(players)
    payload = crash_payload(game, install, flavor, profile)

    {:ok, _} =
      Crashes.ingest_event(game, Map.put(payload, "event_id", random_event_id()), [], %{})

    # One opted-out install so the Players dashboard can show it is excluded.
    {opt_install, opt_profile} = Enum.at(players, 23)

    {:ok, _} =
      Analytics.ingest_batch(game, %{
        "events" => [
          %{
            "event_id" => Ecto.UUID.generate(),
            "name" => hd(event_names),
            "install_id" => opt_install,
            "session_id" => "#{opt_install}-opt",
            "timestamp" => DateTime.to_iso8601(now),
            "app_version" => List.last(flavor.versions),
            "content_version" => "c1",
            "platform" => opt_profile.platform,
            "device_tier" => opt_profile.device_tier,
            "device_model" => opt_profile.device_model,
            "os_name" => opt_profile.os_name,
            "os_version" => opt_profile.os_version,
            "payload" => %{"source" => "seed-opt-out"}
          }
        ]
      })

    {:ok, _} = Chronogame.Players.set_opt_out(game.id, opt_install, true)

    for i <- 1..8 do
      {install, _} = Enum.at(players, i)

      {:ok, _} =
        Feedback.create(game, %{
          "install_id" => install,
          "rating" => Enum.random(2..5),
          "text" => Enum.random(flavor.feedback),
          "app_version" => List.last(flavor.versions),
          "build" => "42",
          "context" => %{"map" => Enum.random(flavor.maps), "camera" => "iso"}
        })
    end
  end

  defp seed_payload("hint_used", flavor) do
    %{
      "attempt_id" => Ecto.UUID.generate(),
      "map" => Enum.random(flavor.maps),
      "target" => Enum.random(flavor[:targets] || ["lantern", "grandma", "ledger"]),
      "source" => Enum.random(["wallet", "ad", "unlimited"]),
      "balance" => Enum.random(0..4)
    }
  end

  defp seed_payload("hint_denied", flavor) do
    %{
      "attempt_id" => Ecto.UUID.generate(),
      "map" => Enum.random(flavor.maps),
      "source" => "wallet",
      "reason" => "insufficient_balance",
      "balance" => 0
    }
  end

  defp seed_payload("hint_empty", flavor) do
    %{
      "attempt_id" => Ecto.UUID.generate(),
      "map" => Enum.random(flavor.maps),
      "source" => Enum.random(["wallet", "ad", "unlimited"]),
      "reason" => "no_remaining_targets",
      "balance" => Enum.random(0..3)
    }
  end

  defp seed_payload("object_found", flavor) do
    target = Enum.random(flavor[:targets] || ["lantern", "grandma", "ledger"])

    %{
      "attempt_id" => Ecto.UUID.generate(),
      "map" => Enum.random(flavor.maps),
      "finds" => [
        %{"id" => target, "hint_used" => Enum.random([true, false])}
      ]
    }
  end

  defp seed_payload("case_started", flavor) do
    %{
      "attempt_id" => Ecto.UUID.generate(),
      "map" => Enum.random(flavor.maps),
      "found" => 0,
      "total" => 8
    }
  end

  defp seed_payload(_name, flavor) do
    %{"map" => Enum.random(flavor.maps), "source" => "seed"}
  end

  defp device_profile(i, platforms) do
    platform = Enum.at(platforms, rem(i, length(platforms)))

    {model, type, os_name, os_version, tier} =
      case platform do
        "android" ->
          Enum.at(
            [
              {"Pixel 8", "phone", "Android", "14", "high"},
              {"Pixel 6a", "phone", "Android", "13", "mid"},
              {"Galaxy A15", "phone", "Android", "14", "low"}
            ],
            rem(i, 3)
          )

        "ios" ->
          Enum.at(
            [
              {"iPhone 15", "phone", "iOS", "17.4", "high"},
              {"iPhone 12", "phone", "iOS", "16.7", "mid"}
            ],
            rem(i, 2)
          )

        "windows" ->
          {"Windows PC", "desktop", "Windows", "11", "high"}

        "web" ->
          {"Chrome", "browser", "Windows", "11", "mid"}

        _ ->
          {"Unknown device", "unknown", platform, "0", "mid"}
      end

    %{
      platform: platform,
      device_model: model,
      device_type: type,
      os_name: os_name,
      os_version: os_version,
      device_tier: tier,
      content_version: Enum.at(["c1", "c2", "c3"], rem(i, 3))
    }
  end

  defp version_for_day(versions, day) do
    latest = List.last(versions)
    oldest = hd(versions)

    cond do
      day <= 2 -> latest
      day <= 6 -> Enum.at(versions, max(length(versions) - 2, 0))
      true -> oldest
    end
  end

  defp crash_payload(game, install, flavor, profile) do
    %{
      "event_id" => random_event_id(),
      "timestamp" => DateTime.to_iso8601(DateTime.utc_now()),
      "platform" => profile.platform,
      "level" => "error",
      "release" => "#{game.slug}@#{Enum.random(flavor.versions)}",
      "environment" => "production",
      "user" => %{"id" => install},
      "tags" => %{"install_id" => install, "session_id" => "#{install}-s1"},
      "exception" => %{
        "values" => [
          %{
            "type" => Enum.random(flavor.crashes),
            "value" => "seeded crash for dashboard demo",
            "stacktrace" => %{
              "frames" => [
                %{
                  "filename" => "res://game/main.gd",
                  "function" => "boot",
                  "lineno" => 12,
                  "in_app" => true
                },
                %{
                  "filename" => "res://game/scene.gd",
                  "function" => Enum.random(["load_map", "spawn_npc", "open_case"]),
                  "lineno" => Enum.random(20..90),
                  "in_app" => true
                }
              ]
            }
          }
        ]
      },
      "breadcrumbs" => %{
        "values" => [
          %{"category" => "nav", "message" => "entered map", "level" => "info"},
          %{"category" => "ui", "message" => "opened journal", "level" => "info"}
        ]
      },
      "contexts" => %{
        "session" => %{"id" => "#{install}-s1"},
        "device" => %{
          "model" => profile.device_model,
          "family" => profile.device_type,
          "name" => profile.device_model
        },
        "os" => %{"name" => profile.os_name, "version" => profile.os_version}
      }
    }
  end

  defp random_event_id do
    Ecto.UUID.generate() |> String.replace("-", "")
  end
end

{loupe, _} = Seeds.ensure_game("Loupe", "loupe", ["android", "ios", "windows"])
{supercreep, _} = Seeds.ensure_game("supercreep", "supercreep", ["web", "windows"])

event_count =
  case Repo.query("SELECT COUNT(*) FROM events") do
    {:ok, %{rows: [[count]]}} -> count
    _ -> 0
  end

if event_count == 0 do
  Seeds.seed_game(loupe, %{
    events: [
      "session_start",
      "map_open",
      "clue_found",
      "hint_used",
      "hint_denied",
      "hint_empty",
      "object_found",
      "case_started",
      "case_complete",
      "shop_view"
    ],
    versions: ["0.4.1", "0.4.2", "0.5.0"],
    maps: ["harbor", "manor", "observatory"],
    targets: ["lantern", "grandma", "ledger", "compass"],
    crashes: ["NullReferenceException", "MapLoadError"],
    feedback: [
      "Loved the harbor case, the lantern clue was great.",
      "Hint timing felt a bit slow on the manor map.",
      "Crashed once after rotating the camera.",
      "Please add colorblind markers for hidden objects."
    ]
  })

  Seeds.seed_game(supercreep, %{
    events: ["session_start", "match_join", "dash", "loot_pickup", "match_end", "emote"],
    versions: ["0.1.0", "0.1.3", "0.2.0"],
    maps: ["foundry", "canopy", "night-market"],
    crashes: ["WebGLContextLost", "TypeError"],
    feedback: [
      "Matchmaking was quick tonight.",
      "Dash feels great on keyboard.",
      "Lost a match to a hitch when too many players spawned."
    ]
  })

  Analytics.refresh_aggregates!()
  IO.puts("Seeded demo events, crashes, and feedback")
else
  IO.puts("Events already present; skipped demo ingest")
end

retention_seeded? =
  case Repo.query("SELECT COUNT(*) FROM players WHERE install_id LIKE '%-cohort-%'") do
    {:ok, %{rows: [[count]]}} -> count > 0
    _ -> false
  end

if retention_seeded? do
  IO.puts("Retention cohorts already present")
else
  RetentionSimulator.simulate(loupe, days: 45, as_of: Date.utc_today())
  RetentionSimulator.simulate(supercreep, days: 45, as_of: Date.utc_today())
  FirstSeen.backfill!()
  Analytics.refresh_aggregates!()
  IO.puts("Seeded retention cohorts for Loupe and supercreep")
end

IO.puts("""

Local admin login:
  email:    #{admin_email}
  password: (the local default, or CHRONOGAME_ADMIN_PASSWORD)
""")
