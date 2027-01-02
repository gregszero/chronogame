defmodule Chronogame.Crashes do
  @moduledoc """
  Sentry-compatible crash ingest, issue grouping, and admin workflow.

  Native symbolication and minidumps are out of scope for v1. See
  `docs/symbolication.md`.
  """

  import Ecto.Query, warn: false
  alias Chronogame.Repo
  alias Chronogame.Crashes.{CrashEvent, Envelope, Fingerprint, Issue, SessionLink}
  alias Chronogame.Players
  alias Chronogame.Storage

  @pubsub Chronogame.PubSub

  def ingest_envelope(game, body) when is_binary(body) do
    with {:ok, envelope} <- Envelope.parse(body) do
      event_item = Enum.find(envelope.items, &(&1.type in ["event", "transaction"]))
      attachments = Enum.filter(envelope.items, &(&1.type == "attachment"))

      cond do
        is_nil(event_item) ->
          {:ok, %{id: envelope.headers["event_id"], stored: false}}

        event_item.type == "transaction" ->
          {:ok, %{id: envelope.headers["event_id"], stored: false}}

        true ->
          case Jason.decode(event_item.payload) do
            {:ok, event} -> ingest_event(game, event, attachments, envelope.headers)
            _ -> {:error, :malformed_event}
          end
      end
    end
  end

  def ingest_store(game, body) when is_binary(body) do
    with {:ok, event} <- Envelope.parse_store(body) do
      ingest_event(game, event, [], %{})
    end
  end

  def ingest_event(game, event, attachments \\ [], envelope_headers \\ %{}) when is_map(event) do
    event = stringify(event)
    event_id = normalize_event_id(event["event_id"] || envelope_headers["event_id"])
    received_at = DateTime.utc_now()
    occurred_at = parse_timestamp(event["timestamp"]) || received_at

    if existing = Repo.get_by(CrashEvent, game_id: game.id, event_id: event_id) do
      {:ok, %{id: existing.event_id, stored: true, duplicate: true, issue_id: existing.issue_id}}
    else
      {fingerprint, _material} = Fingerprint.compute(event)
      {player, user_key} = resolve_player(game, event)
      {:ok, link} = SessionLink.resolve(game.id, player, event, occurred_at)
      stored_attachments = store_attachments(game, event_id, attachments)

      Repo.transact(fn ->
        {issue, status_change} = upsert_issue(game, event, fingerprint, occurred_at)
        maybe_record_user(issue, user_key)

        attrs = %{
          game_id: game.id,
          issue_id: issue.id,
          player_id: player && player.id,
          event_id: event_id,
          session_id: link.session_id,
          attempt_id: link.attempt_id,
          session_link_source: link.source,
          release: event["release"],
          platform: event["platform"],
          level: event["level"] || "error",
          message: Fingerprint.title(event),
          payload: event,
          attachments: stored_attachments,
          occurred_at: occurred_at,
          received_at: received_at
        }

        case %CrashEvent{} |> CrashEvent.changeset(attrs) |> Repo.insert() do
          {:ok, crash} ->
            issue = refresh_issue_counts(issue, occurred_at, event)
            {:ok, %{crash: crash, issue: issue, status_change: status_change}}

          {:error, changeset} ->
            {:error, changeset}
        end
      end)
      |> case do
        {:ok, %{crash: crash, issue: issue, status_change: status_change}} ->
          broadcast_issue(game, issue, status_change)

          {:ok,
           %{id: crash.event_id, stored: true, issue_id: issue.id, status_change: status_change}}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  def open_count(nil), do: 0

  def open_count(game_id) do
    Repo.one(
      from i in Issue,
        where: i.game_id == ^game_id and i.status == "unresolved",
        select: count(i.id)
    ) || 0
  end

  def list_issues(game_id, opts \\ []) do
    status = Keyword.get(opts, :status)
    limit = Keyword.get(opts, :limit, 50)

    query =
      from i in Issue,
        where: i.game_id == ^game_id,
        order_by: [desc: i.last_seen_at],
        limit: ^limit

    query =
      case status do
        nil -> query
        "all" -> query
        other -> from i in query, where: i.status == ^other
      end

    Repo.all(query)
  end

  def list_recent_issues(game_id \\ nil, limit \\ 6) do
    query =
      from i in Issue,
        order_by: [desc: i.last_seen_at],
        limit: ^limit,
        preload: [:game]

    query = if game_id, do: from(i in query, where: i.game_id == ^game_id), else: query
    Repo.all(query)
  end

  def get_issue!(game_id, id) do
    Repo.one!(from i in Issue, where: i.game_id == ^game_id and i.id == ^id, preload: [:game])
  end

  def latest_event(issue_id) do
    Repo.one(
      from e in CrashEvent,
        where: e.issue_id == ^issue_id,
        order_by: [desc: e.occurred_at],
        limit: 1,
        preload: [:player]
    )
    |> maybe_link()
  end

  def list_issue_events(issue_id, limit \\ 20) do
    Repo.all(
      from e in CrashEvent,
        where: e.issue_id == ^issue_id,
        order_by: [desc: e.occurred_at],
        limit: ^limit,
        preload: [:player]
    )
    |> Enum.map(&maybe_link/1)
  end

  def get_issue_event!(issue_id, event_id) when is_binary(event_id) do
    normalized = event_id |> String.replace("-", "") |> String.downcase()

    Repo.one!(
      from e in CrashEvent,
        where: e.issue_id == ^issue_id and e.event_id == ^normalized,
        preload: [:player, :issue]
    )
    |> maybe_link()
  end

  def list_session_crashes(game_id, session_id) when is_binary(session_id) do
    Repo.all(
      from e in CrashEvent,
        where: e.game_id == ^game_id and e.session_id == ^session_id,
        order_by: [asc: e.occurred_at],
        preload: [:issue]
    )
  end

  def list_issue_replay_sessions(game_id, issue_id) do
    SessionLink.list_issue_replay_sessions(game_id, issue_id)
  end

  def replay_target(%CrashEvent{} = crash), do: SessionLink.replay_target(crash)

  def ensure_session_link(%CrashEvent{} = crash), do: SessionLink.ensure_cached(crash)

  def set_status(%Issue{} = issue, status) when status in ~w(unresolved resolved ignored) do
    issue
    |> Issue.changeset(%{status: status})
    |> Repo.update()
  end

  def create_manual_issue(game, attrs) when is_map(attrs) do
    now = DateTime.utc_now()
    fingerprint = attrs[:fingerprint] || attrs["fingerprint"]

    case Repo.get_by(Issue, game_id: game.id, fingerprint: fingerprint) do
      %Issue{} = issue ->
        {:ok, issue}

      nil ->
        %Issue{}
        |> Issue.changeset(%{
          game_id: game.id,
          fingerprint: fingerprint,
          title: attrs[:title] || attrs["title"] || "Manual issue",
          exception_type: attrs[:exception_type] || attrs["exception_type"],
          culprit: attrs[:culprit] || attrs["culprit"],
          status: "unresolved",
          event_count: 0,
          user_count: 0,
          first_seen_at: now,
          last_seen_at: now,
          last_release: attrs[:last_release] || attrs["last_release"],
          last_platform: attrs[:last_platform] || attrs["last_platform"]
        })
        |> Repo.insert()
    end
  end

  def stack_frames(payload) when is_map(payload) do
    values =
      cond do
        is_map(payload["exception"]) -> List.wrap(payload["exception"]["values"])
        true -> []
      end

    frames =
      values
      |> List.last()
      |> case do
        %{"stacktrace" => %{"frames" => frames}} when is_list(frames) -> frames
        _ -> get_in(payload, ["stacktrace", "frames"]) || []
      end

    Enum.reverse(List.wrap(frames))
  end

  def breadcrumbs(payload) when is_map(payload) do
    cond do
      is_map(payload["breadcrumbs"]) -> List.wrap(payload["breadcrumbs"]["values"])
      is_list(payload["breadcrumbs"]) -> payload["breadcrumbs"]
      true -> []
    end
  end

  def tags(payload) when is_map(payload) do
    case payload["tags"] do
      map when is_map(map) ->
        map

      list when is_list(list) ->
        Map.new(list, fn
          [k, v] -> {k, v}
          %{"key" => k, "value" => v} -> {k, v}
          other -> {inspect(other), ""}
        end)

      _ ->
        %{}
    end
  end

  defp upsert_issue(game, event, fingerprint, occurred_at) do
    title = Fingerprint.title(event)
    culprit = Fingerprint.culprit(event)
    exception_type = Fingerprint.exception_type(event)

    case Repo.get_by(Issue, game_id: game.id, fingerprint: fingerprint) do
      nil ->
        {:ok, issue} =
          %Issue{}
          |> Issue.changeset(%{
            game_id: game.id,
            fingerprint: fingerprint,
            title: title,
            exception_type: exception_type,
            culprit: culprit,
            status: "unresolved",
            event_count: 0,
            user_count: 0,
            first_seen_at: occurred_at,
            last_seen_at: occurred_at,
            last_release: event["release"],
            last_platform: event["platform"]
          })
          |> Repo.insert()

        {issue, :new}

      %Issue{status: "resolved"} = issue ->
        {:ok, issue} =
          issue
          |> Issue.changeset(%{
            status: "unresolved",
            title: title,
            last_release: event["release"] || issue.last_release,
            last_platform: event["platform"] || issue.last_platform
          })
          |> Repo.update()

        {issue, :regressed}

      issue ->
        {issue, :updated}
    end
  end

  defp refresh_issue_counts(issue, occurred_at, event) do
    event_count =
      Repo.one(from e in CrashEvent, where: e.issue_id == ^issue.id, select: count(e.id)) || 0

    user_count =
      Repo.one(
        from u in "crash_issue_users",
          where: u.issue_id == ^dump_uuid(issue.id),
          select: count(u.id)
      ) || 0

    {:ok, issue} =
      issue
      |> Issue.changeset(%{
        event_count: event_count,
        user_count: user_count,
        last_seen_at: max_dt(issue.last_seen_at, occurred_at),
        last_release: event["release"] || issue.last_release,
        last_platform: event["platform"] || issue.last_platform
      })
      |> Repo.update()

    issue
  end

  defp maybe_record_user(_issue, nil), do: :ok

  defp maybe_record_user(issue, user_key) do
    Repo.insert_all(
      "crash_issue_users",
      [%{id: dump_uuid(Ecto.UUID.generate()), issue_id: dump_uuid(issue.id), user_key: user_key}],
      on_conflict: :nothing,
      conflict_target: [:issue_id, :user_key]
    )

    :ok
  end

  defp resolve_player(game, event) do
    user = event["user"] || %{}
    tags = tags(event)

    install_id =
      user["id"] || user["username"] || tags["install_id"] || tags["chronogame.install_id"] ||
        get_in(event, ["extra", "install_id"])

    player =
      if is_binary(install_id) and install_id != "" do
        {:ok, player} =
          Players.upsert_from_event(
            game.id,
            Map.merge(
              %{
                install_id: install_id,
                platform: event["platform"]
              },
              device_attrs_from_sentry(event)
            )
          )

        player
      end

    user_key = (player && player.install_id) || install_id
    {player, user_key}
  end

  defp maybe_link(nil), do: nil
  defp maybe_link(%CrashEvent{} = crash), do: SessionLink.ensure_cached(crash)

  defp store_attachments(game, event_id, attachments) do
    Enum.map(attachments, fn item ->
      filename = item.headers["filename"] || "attachment"
      content_type = item.headers["content_type"] || "application/octet-stream"
      payload = item.payload || ""
      size = byte_size(payload)

      if size > Storage.inline_limit() do
        key = "crashes/#{game.slug}/#{event_id}/#{filename}"

        case Storage.put(key, payload, content_type) do
          {:ok, _} ->
            %{
              "filename" => filename,
              "content_type" => content_type,
              "size" => size,
              "storage" => "s3_or_local",
              "key" => key
            }

          {:error, _reason} ->
            %{
              "filename" => filename,
              "content_type" => content_type,
              "size" => size,
              "storage" => "skipped"
            }
        end
      else
        %{
          "filename" => filename,
          "content_type" => content_type,
          "size" => size,
          "storage" => "inline",
          "data" => Base.encode64(payload)
        }
      end
    end)
  end

  defp broadcast_issue(game, issue, status_change) do
    payload = {:issue_updated, issue, status_change}
    Phoenix.PubSub.broadcast(@pubsub, "issues:all", payload)
    Phoenix.PubSub.broadcast(@pubsub, "issues:#{game.id}", payload)
    Phoenix.PubSub.broadcast(@pubsub, "dashboard:all", {:metrics_tick, game.id})
    Phoenix.PubSub.broadcast(@pubsub, "dashboard:#{game.id}", {:metrics_tick, game.id})
  end

  defp device_attrs_from_sentry(event) when is_map(event) do
    device = nested_map(event, ["contexts", "device"])
    os = nested_map(event, ["contexts", "os"])

    %{
      device_model: sentry_text(device["model"] || device["name"]),
      device_type: sentry_text(device["family"] || device["type"] || device["arch"]),
      os_name: sentry_text(os["name"]),
      os_version: sentry_text(os["version"] || os["build"])
    }
  end

  defp nested_map(map, [key]) when is_map(map) do
    case map[key] do
      nested when is_map(nested) -> stringify(nested)
      _ -> %{}
    end
  end

  defp nested_map(map, [key | rest]) when is_map(map) do
    nested_map(map[key] || %{}, rest)
  end

  defp nested_map(_, _), do: %{}

  defp sentry_text(value) when is_binary(value) do
    value = String.trim(value)
    if value == "", do: nil, else: value
  end

  defp sentry_text(value) when is_number(value), do: to_string(value)
  defp sentry_text(_), do: nil

  defp stringify(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp normalize_event_id(nil), do: Ecto.UUID.generate() |> String.replace("-", "")

  defp normalize_event_id(id) when is_binary(id) do
    id |> String.replace("-", "") |> String.downcase()
  end

  defp parse_timestamp(nil), do: nil
  defp parse_timestamp(value) when is_integer(value), do: DateTime.from_unix!(value)
  defp parse_timestamp(value) when is_float(value), do: DateTime.from_unix!(trunc(value))

  defp parse_timestamp(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _} -> dt
      _ -> nil
    end
  end

  defp parse_timestamp(_), do: nil

  defp max_dt(nil, b), do: b
  defp max_dt(a, b), do: if(DateTime.compare(a, b) == :gt, do: a, else: b)

  defp dump_uuid(value) do
    {:ok, dumped} = Ecto.UUID.dump(value)
    dumped
  end
end
