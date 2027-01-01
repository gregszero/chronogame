defmodule Chronogame.Analytics.RetentionSimulator do
  @moduledoc """
  Deterministic historical cohorts for local retention dashboards and tests.

  Writes players, events, first-seen rows, and daily activity without going
  through ingest, so timestamps can sit outside the 7-day client skew window.
  """

  alias Chronogame.Analytics.FirstSeen
  alias Chronogame.Players.Player
  alias Chronogame.Repo

  @platforms ~w(android ios windows)
  @versions ~w(0.4.2 0.5.0 0.5.1)
  @locales ~w(en-US pt-BR de-DE ja-JP)

  def simulate(game, opts \\ []) do
    as_of = Keyword.get(opts, :as_of, Date.utc_today())
    days = Keyword.get(opts, :days, 45)
    prefix = Keyword.get(opts, :prefix, "#{game.slug}-cohort")

    for day_offset <- days..1//-1 do
      install_on = Date.add(as_of, -day_offset)
      cohort_size = 8 + rem(day_offset, 5)

      for i <- 1..cohort_size do
        install = "#{prefix}-#{Date.to_iso8601(install_on)}-#{pad(i)}"
        platform = Enum.at(@platforms, rem(i + day_offset, length(@platforms)))
        version = Enum.at(@versions, rem(i, length(@versions)))
        locale = Enum.at(@locales, rem(i + day_offset, length(@locales)))
        player = insert_player(game.id, install, install_on, platform, version, locale)

        insert_event(
          game.id,
          player,
          install,
          install_on,
          "session_start",
          platform,
          version,
          locale
        )

        for return_day <- return_days(i, day_offset, as_of, install_on) do
          insert_event(
            game.id,
            player,
            install,
            return_day,
            "heartbeat",
            platform,
            version,
            locale
          )
        end
      end
    end

    FirstSeen.backfill!()
    :ok
  end

  def insert_fixture_player(game, attrs) do
    install_on = attrs.install_on
    seen_at = datetime(install_on, attrs[:hour] || 12)

    player =
      insert_player(
        game.id,
        attrs.install_id,
        install_on,
        attrs[:platform] || "android",
        attrs[:app_version] || "0.5.0",
        attrs[:locale] || "en-US",
        seen_at,
        attrs[:opt_out] || false,
        attrs[:anonymized_at]
      )

    events =
      attrs[:events] || [%{day: install_on, name: attrs[:install_event] || "session_start"}]

    Enum.each(events, fn event ->
      day = event[:day] || event.day
      name = event[:name] || event.name

      insert_event(
        game.id,
        player,
        attrs.install_id,
        day,
        name,
        attrs[:platform] || "android",
        attrs[:app_version] || "0.5.0",
        attrs[:locale] || "en-US",
        event[:hour] || 12,
        event[:payload] || %{}
      )
    end)

    player
  end

  defp return_days(i, _day_offset, as_of, install_on) do
    last_day = min(30, Date.diff(as_of, install_on))
    loyalty = rem(i * 7 + Date.day_of_year(install_on), 10)

    1..max(last_day, 0)//1
    |> Enum.filter(&returns_on?(loyalty, &1))
    |> Enum.map(&Date.add(install_on, &1))
  end

  defp returns_on?(_loyalty, day) when day > 30, do: false

  defp returns_on?(loyalty, day) do
    chance = max(1, 9 - div(day, 4))
    loyalty < chance or (day in [1, 3, 7, 14, 30] and loyalty < chance + 1)
  end

  defp insert_player(game_id, install, day, platform, version, locale) do
    insert_player(game_id, install, day, platform, version, locale, datetime(day, 12), false, nil)
  end

  defp insert_player(
         game_id,
         install,
         _day,
         platform,
         version,
         locale,
         seen_at,
         opt_out,
         anonymized_at
       ) do
    case Repo.get_by(Player, game_id: game_id, install_id: install) do
      nil ->
        %Player{}
        |> Player.changeset(%{
          game_id: game_id,
          install_id: install,
          platform: platform,
          app_version: version,
          locale: locale,
          first_seen_at: seen_at,
          last_seen_at: seen_at,
          analytics_opt_out: opt_out,
          anonymized_at: anonymized_at
        })
        |> Repo.insert!()

      player ->
        player
    end
  end

  defp insert_event(game_id, player, install, day, name, platform, version, locale) do
    insert_event(game_id, player, install, day, name, platform, version, locale, 12, %{})
  end

  defp insert_event(
         game_id,
         player,
         install,
         day,
         name,
         platform,
         version,
         locale,
         hour,
         payload
       ) do
    time = datetime(day, hour)

    Repo.insert_all("events", [
      %{
        time: time,
        game_id: dump_uuid(game_id),
        event_id: dump_uuid(Ecto.UUID.generate()),
        name: name,
        schema_version: 1,
        player_id: dump_uuid(player.id),
        install_id: install,
        session_id: "#{install}-#{Date.to_iso8601(day)}",
        client_timestamp: time,
        server_timestamp: time,
        app_version: version,
        platform: platform,
        locale: locale,
        entitlements: %{},
        payload: payload
      }
    ])

    FirstSeen.record_event(game_id, player.id, %{
      time: time,
      name: name,
      platform: platform,
      app_version: version,
      locale: locale,
      payload: payload
    })
  end

  defp datetime(day, hour) do
    DateTime.new!(day, Time.new!(hour, 0, 0), "Etc/UTC")
    |> Map.put(:microsecond, {0, 6})
  end

  defp pad(i), do: i |> Integer.to_string() |> String.pad_leading(2, "0")

  defp dump_uuid(value) do
    {:ok, dumped} = Ecto.UUID.dump(value)
    dumped
  end
end
