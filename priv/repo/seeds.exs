# Seeds for local dashboard demo data.
#
#     mix ecto.seed
#     mix setup

alias Chronogame.{
  Accounts,
  Analytics,
  Crashes,
  Experiments,
  Feedback,
  Games,
  Heatmaps,
  Maps,
  Players,
  Repo,
  Replays
}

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
    target = Enum.random(flavor[:targets] || ["lantern", "grandma", "ledger"])
    {x, y} = object_xy(target)

    %{
      "attempt_id" => Ecto.UUID.generate(),
      "map" => Enum.random(flavor.maps),
      "target" => target,
      "source" => Enum.random(["wallet", "ad", "unlimited"]),
      "balance" => Enum.random(0..4),
      "x" => x,
      "y" => y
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
    {x, y} = object_xy(target)

    %{
      "attempt_id" => Ecto.UUID.generate(),
      "map" => Enum.random(flavor.maps),
      "finds" => [
        %{"id" => target, "hint_used" => Enum.random([true, false]), "x" => x, "y" => y}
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

  defp object_xy("lantern"), do: {2.4, 10.2}
  defp object_xy("grandma"), do: {-4.1, 16.4}
  defp object_xy("ledger"), do: {8.0, 6.5}
  defp object_xy("compass"), do: {0.2, 18.1}
  defp object_xy(_), do: {1.0, 8.0}

  defp crash_payload(game, install, flavor, profile) do
    %{
      "event_id" => random_event_id(),
      "timestamp" => DateTime.to_iso8601(DateTime.utc_now()),
      "platform" => profile.platform,
      "level" => "error",
      "release" => "#{game.slug}@#{Enum.random(flavor.versions)}",
      "environment" => "production",
      "user" => %{"id" => install},
      "tags" => %{
        "install_id" => install,
        "session_id" => "#{install}-s1",
        "chronogame.session_id" => "#{install}-s1"
      },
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

  def seed_map_images(game) do
    Enum.each(heatmap_maps(), fn map ->
      if map.image? do
        {width, height} = image_size_for(map.bounds)
        image = demo_png(width, height, map)

        {:ok, _} =
          Maps.put_map(game, map.id, image, "image/png", %{
            "version" => map.version,
            "name" => map.name,
            "bounds" => stringify_bounds(map.bounds)
          })
      end
    end)
  end

  def seed_heatmaps(game) do
    maps = heatmap_maps()

    {:ok, _} = Players.set_opt_out(game.id, "loupe-heatmap-optout", true)

    platforms = game.platforms
    versions = ["c2", "c3"]

    for i <- 1..18, map <- maps do
      install = "loupe-heatmap-#{String.pad_leading(Integer.to_string(i), 3, "0")}"
      platform = Enum.random(platforms)
      version = Enum.random(versions)
      session = "#{install}-#{map.id}"

      started =
        DateTime.add(
          DateTime.utc_now(),
          -Enum.random(0..10) * 86_400 - Enum.random(0..8_000),
          :second
        )

      {:ok, _} =
        Players.upsert_from_event(game.id, %{
          install_id: install,
          platform: platform,
          seen_at: started
        })

      chunk = demo_chunk(session, install, map, version, started, i)
      raw = Jason.encode!(chunk)
      {:ok, _} = Replays.ingest_chunk(game, chunk, raw)
    end

    # Opted-out player traffic must not land on the heatmap.
    opt_map = hd(maps)

    opt_chunk =
      demo_chunk("optout-harbor", "loupe-heatmap-optout", opt_map, "c3", DateTime.utc_now(), 99)

    {:ok, %{status: "opted_out"}} =
      Replays.ingest_chunk(game, opt_chunk, Jason.encode!(opt_chunk))
  end

  defp heatmap_maps do
    [
      %{
        id: "harbor",
        name: "Harbor",
        version: "c3",
        bounds: %{min_x: -12.5, min_y: 4.0, max_x: 18.0, max_y: 22.5},
        image?: true,
        palette: {18, 52, 86}
      },
      %{
        id: "manor",
        name: "Manor",
        version: "c3",
        bounds: %{min_x: -8.0, min_y: -6.0, max_x: 16.0, max_y: 14.0},
        image?: true,
        palette: {62, 38, 28}
      },
      %{
        id: "observatory",
        name: "Observatory",
        version: "c2",
        bounds: %{min_x: -10.0, min_y: 0.0, max_x: 10.0, max_y: 20.0},
        image?: false,
        palette: {24, 28, 48}
      }
    ]
  end

  defp demo_chunk(session, install, map, version, started, seed) do
    objects = [
      {"lantern", 2.4, 10.2},
      {"grandma", -4.1, 16.4},
      {"ledger", 8.0, 6.5},
      {"compass", 0.2, 18.1}
    ]

    {obj, ox, oy} = Enum.at(objects, rem(seed, 4))
    stuck_x = ox + 3.2
    stuck_y = oy - 2.1

    tap_frames =
      for n <- 0..11 do
        %{
          "t" => 400 + n * 180,
          "k" => "tap",
          "x" => ox + :rand.uniform() * 1.2 - 0.6,
          "y" => oy + :rand.uniform() * 1.2 - 0.6,
          "sx" => 640,
          "sy" => 360,
          "r" => if(n == 11, do: "found", else: "wrong"),
          "obj" => if(n == 11, do: obj, else: nil)
        }
      end

    stuck_taps =
      for n <- 0..5 do
        %{
          "t" => 3_200 + n * 220,
          "k" => "tap",
          "x" => stuck_x + :rand.uniform() * 0.4,
          "y" => stuck_y + :rand.uniform() * 0.4,
          "sx" => 700,
          "sy" => 400,
          "r" => "none"
        }
      end

    %{
      "session_id" => session,
      "player_id" => install,
      "attempt_id" => "att-#{session}",
      "map" => map.id,
      "map_version" => version,
      "seq" => 0,
      "started_at" => DateTime.to_iso8601(started),
      "viewport" => %{"w" => 1280, "h" => 720},
      "bounds" => stringify_bounds(map.bounds),
      "frames" =>
        [
          %{"t" => 0, "k" => "state", "screen" => "case"},
          %{
            "t" => 80,
            "k" => "cam",
            "x" => ox,
            "y" => oy,
            "zoom" => 1.1,
            "yaw" => 12,
            "fp" => [[ox - 3, oy + 3], [ox + 3, oy + 3], [ox + 3, oy - 3], [ox - 3, oy - 3]]
          },
          %{"t" => 200, "k" => "focus", "on" => true}
        ] ++
          tap_frames ++
          stuck_taps ++
          [
            %{
              "t" => 12_400,
              "k" => "cam",
              "x" => stuck_x,
              "y" => stuck_y,
              "zoom" => 1.4,
              "yaw" => 8
            },
            %{"t" => 12_600, "k" => "hint", "target" => obj, "x" => ox, "y" => oy},
            %{"t" => 12_800, "k" => "focus", "on" => false},
            %{"t" => 13_200, "k" => "found", "obj" => obj, "x" => ox, "y" => oy}
          ]
    }
  end

  defp image_size_for(bounds) do
    span_x = bounds.max_x - bounds.min_x
    span_y = bounds.max_y - bounds.min_y
    width = 640
    height = max(160, round(width * span_y / span_x))
    {width, height}
  end

  defp stringify_bounds(bounds) do
    %{
      "min_x" => bounds.min_x,
      "min_y" => bounds.min_y,
      "max_x" => bounds.max_x,
      "max_y" => bounds.max_y
    }
  end

  defp demo_png(width, height, map) do
    {br, bg, bb} = map.palette

    raw =
      for y <- 0..(height - 1), into: <<>> do
        row =
          for x <- 0..(width - 1), into: <<>> do
            nx = x / width
            ny = y / height
            dock = ny > 0.62
            path = abs(nx - 0.48) < 0.04
            building = nx > 0.18 and nx < 0.34 and ny > 0.22 and ny < 0.48
            glow = (nx - 0.72) * (nx - 0.72) + (ny - 0.38) * (ny - 0.38) < 0.012

            {r, g, b} =
              cond do
                glow -> {min(255, br + 140), min(255, bg + 90), min(255, bb + 20)}
                building -> {min(255, br + 40), min(255, bg + 24), min(255, bb + 10)}
                path -> {min(255, br + 28), min(255, bg + 22), min(255, bb + 16)}
                dock -> {max(0, br - 8), min(255, bg + 18), min(255, bb + 30)}
                true -> {br + trunc(ny * 20), bg + trunc(nx * 16), bb + trunc((1 - ny) * 18)}
              end

            <<r, g, b>>
          end

        <<0, row::binary>>
      end

    png_bytes(width, height, raw)
  end

  defp png_bytes(width, height, raw) do
    ihdr = <<width::32, height::32, 8, 2, 0, 0, 0>>
    idat = :zlib.compress(raw)

    <<137, 80, 78, 71, 13, 10, 26, 10>> <>
      png_chunk("IHDR", ihdr) <>
      png_chunk("IDAT", idat) <>
      png_chunk("IEND", <<>>)
  end

  defp png_chunk(type, data) do
    crc = :erlang.crc32(type <> data)
    <<byte_size(data)::32, type::binary, data::binary, crc::32>>
  end
end

{loupe, _} = Seeds.ensure_game("Loupe", "loupe", ["android", "ios", "windows"])
{supercreep, _} = Seeds.ensure_game("supercreep", "supercreep", ["web", "windows"])

if is_nil(Experiments.get_experiment_by_key(loupe.id, "hint_difficulty")) do
  params = Experiments.loupe_hint_params()

  {:ok, experiment} =
    Experiments.create_experiment(
      loupe,
      %{
        "name" => "Hint difficulty",
        "key" => "hint_difficulty",
        "description" =>
          "Loupe hint cooldown, starting balance, rank-up grants, and escalating steps.",
        "primary_metrics" => Chronogame.Experiments.Metrics.default_keys()
      },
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
          "name" => "Generous hints",
          "weight" => 1,
          "params" => params["generous"],
          "is_control" => false
        }
      ]
    )

  {:ok, _} = Experiments.set_status(experiment, "running")
  IO.puts("Seeded Loupe hint_difficulty experiment")
end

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

replay_count =
  case Repo.query("SELECT COUNT(*) FROM replay_chunks") do
    {:ok, %{rows: [[count]]}} -> count
    _ -> 0
  end

Seeds.seed_map_images(loupe)

if replay_count == 0 do
  Seeds.seed_heatmaps(loupe)
  Heatmaps.refresh_aggregates!()
  IO.puts("Seeded map images, replay chunks, and heatmap points")
else
  IO.puts("Replay chunks already present; skipped heatmap replay ingest")
end

IO.puts("""

Local admin login:
  email:    #{admin_email}
  password: (the local default, or CHRONOGAME_ADMIN_PASSWORD)
""")
