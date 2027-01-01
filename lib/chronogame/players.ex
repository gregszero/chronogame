defmodule Chronogame.Players do
  @moduledoc """
  Anonymous per-game players keyed by install_id.
  """

  import Ecto.Query, warn: false
  alias Chronogame.Repo
  alias Chronogame.Players.{Player, Session}

  def list_players(game_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)
    search = Keyword.get(opts, :search)

    query =
      from p in Player,
        where: p.game_id == ^game_id and is_nil(p.anonymized_at),
        order_by: [desc: p.last_seen_at],
        limit: ^limit

    query =
      if is_binary(search) and search != "" do
        like = "%#{search}%"
        from p in query, where: ilike(p.install_id, ^like) or ilike(p.external_player_id, ^like)
      else
        query
      end

    Repo.all(query)
  end

  def get_player!(game_id, id) do
    Repo.one!(from p in Player, where: p.game_id == ^game_id and p.id == ^id)
  end

  def get_player_by_install(game_id, install_id) do
    Repo.get_by(Player, game_id: game_id, install_id: install_id)
  end

  def upsert_from_event(game_id, attrs) do
    install_id = attrs[:install_id] || attrs["install_id"]
    now = attrs[:seen_at] || DateTime.utc_now()

    if is_nil(install_id) or install_id == "" do
      {:ok, nil}
    else
      player =
        case get_player_by_install(game_id, install_id) do
          nil ->
            %Player{
              game_id: game_id,
              install_id: install_id,
              first_seen_at: now,
              last_seen_at: now
            }

          existing ->
            existing
        end

      newer_or_equal? =
        is_nil(player.id) or is_nil(player.last_seen_at) or
          DateTime.compare(now, player.last_seen_at) != :lt

      latest = fn key, current ->
        if newer_or_equal?, do: latest_attr(attrs, key, current), else: current
      end

      changes = %{
        external_player_id: latest.(:player_id, player.external_player_id),
        platform: latest.(:platform, player.platform),
        app_version: latest.(:app_version, player.app_version),
        content_version: latest.(:content_version, player.content_version),
        device_tier: latest.(:device_tier, player.device_tier),
        device_model: latest.(:device_model, player.device_model),
        device_type: latest.(:device_type, player.device_type),
        os_name: latest.(:os_name, player.os_name),
        os_version: latest.(:os_version, player.os_version),
        locale: latest.(:locale, player.locale),
        last_seen_at: max_dt(player.last_seen_at, now),
        first_seen_at: min_dt(player.first_seen_at, now)
      }

      changes =
        case opt_out_value(attrs) do
          nil -> changes
          value -> Map.put(changes, :analytics_opt_out, value)
        end

      player
      |> Player.changeset(Map.put(changes, :game_id, game_id) |> Map.put(:install_id, install_id))
      |> Repo.insert_or_update()
    end
  end

  def set_opt_out(game_id, install_id, opted_out?) when is_boolean(opted_out?) do
    case upsert_from_event(game_id, %{install_id: install_id, analytics_opt_out: opted_out?}) do
      {:ok, player} -> {:ok, player}
      other -> other
    end
  end

  def touch_session(game_id, player_id, session_id, attrs) when is_binary(session_id) do
    now = attrs[:seen_at] || DateTime.utc_now()

    session =
      case Repo.get_by(Session, game_id: game_id, session_id: session_id) do
        nil ->
          %Session{
            game_id: game_id,
            player_id: player_id,
            session_id: session_id,
            started_at: now,
            last_event_at: now,
            event_count: 0
          }

        existing ->
          existing
      end

    session
    |> Session.changeset(%{
      game_id: game_id,
      player_id: player_id || session.player_id,
      session_id: session_id,
      platform: attrs[:platform] || session.platform,
      app_version: attrs[:app_version] || session.app_version,
      started_at: session.started_at || now,
      last_event_at: now,
      event_count: (session.event_count || 0) + 1
    })
    |> Repo.insert_or_update()
  end

  def touch_session(_game_id, _player_id, _session_id, _attrs), do: {:ok, nil}

  def list_sessions(player_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 50)

    Repo.all(
      from s in Session,
        where: s.player_id == ^player_id,
        order_by: [desc: s.last_event_at],
        limit: ^limit
    )
  end

  def active_counts(game_id \\ nil, window_seconds \\ 300) do
    cutoff = DateTime.add(DateTime.utc_now(), -window_seconds, :second)

    sessions_query =
      from s in Session,
        where: s.last_event_at >= ^cutoff,
        select: %{
          sessions: count(s.id),
          players: count(s.player_id, :distinct)
        }

    sessions_query =
      if game_id,
        do: from(s in sessions_query, where: s.game_id == ^game_id),
        else: sessions_query

    Repo.one(sessions_query) || %{sessions: 0, players: 0}
  end

  defp opt_out_value(attrs) do
    cond do
      Map.has_key?(attrs, :analytics_opt_out) -> truthy?(attrs[:analytics_opt_out])
      Map.has_key?(attrs, "analytics_opt_out") -> truthy?(attrs["analytics_opt_out"])
      true -> nil
    end
  end

  defp truthy?(value) when value in [true, "true", "1", 1], do: true
  defp truthy?(_), do: false

  defp latest_attr(attrs, key, current) do
    value = attrs[key] || attrs[Atom.to_string(key)]

    cond do
      is_binary(value) and String.trim(value) != "" -> String.trim(value)
      true -> current
    end
  end

  defp max_dt(nil, b), do: b
  defp max_dt(a, b), do: if(DateTime.compare(a, b) == :gt, do: a, else: b)

  defp min_dt(nil, b), do: b
  defp min_dt(a, b), do: if(DateTime.compare(a, b) == :lt, do: a, else: b)
end
