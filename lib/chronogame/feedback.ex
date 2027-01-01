defmodule Chronogame.Feedback do
  @moduledoc """
  Player feedback inbox, triage workflow, and rating insights.

  Feedback is an explicit player action and is stored even when the player has
  opted out of analytics. Event timelines and replay links stay hidden for
  opted-out players. Privacy deletion removes the entries and screenshots.
  """

  import Ecto.Query, warn: false

  alias Chronogame.Analytics.Event
  alias Chronogame.Crashes
  alias Chronogame.Feedback.Entry
  alias Chronogame.Players
  alias Chronogame.Players.Session
  alias Chronogame.Repo
  alias Chronogame.Replays
  alias Chronogame.Storage

  @pubsub Chronogame.PubSub
  @replay_lead_ms 5_000
  @event_window_seconds 15 * 60

  def kinds, do: Entry.kinds()
  def statuses_for(kind), do: Entry.statuses_for(kind)
  def severities, do: Entry.severities()

  def create(game, attrs) when is_map(attrs) do
    attrs = stringify(attrs)
    install_id = attrs["install_id"] || attrs["player_id"]
    context = stringify_context(attrs["context"] || %{})

    player =
      if is_binary(install_id) and install_id != "" do
        {:ok, player} =
          Players.upsert_from_event(game.id, %{
            install_id: install_id,
            platform: attrs["platform"] || context["platform"],
            app_version: attrs["app_version"]
          })

        player
      end

    body = blank_to_nil(attrs["text"] || attrs["body"] || attrs["message"])
    rating = parse_rating(attrs["rating"])
    kind = normalize_kind(attrs["kind"] || attrs["type"], rating, body)

    params = %{
      game_id: game.id,
      player_id: player && player.id,
      install_id: install_id,
      rating: rating,
      body: body,
      screenshot_key: blank_to_nil(attrs["screenshot_key"]),
      app_version: blank_to_nil(attrs["app_version"]),
      build: blank_to_nil(attrs["build"] || attrs["build_version"]),
      map_id: extract_map_id(attrs, context),
      context: context,
      kind: kind,
      status: Entry.default_status(kind),
      session_id: extract_id(attrs, context, ["session_id", "session"]),
      attempt_id: extract_id(attrs, context, ["attempt_id", "attempt"]),
      platform: extract_platform(attrs, context, player),
      severity: normalize_severity(attrs["severity"] || context["severity"]),
      steps: blank_to_nil(attrs["steps"] || context["steps"]),
      expected:
        blank_to_nil(attrs["expected"] || attrs["expected_behavior"] || context["expected"]),
      actual: blank_to_nil(attrs["actual"] || attrs["actual_behavior"] || context["actual"]),
      plus_one_count: 0
    }

    case %Entry{} |> Entry.changeset(params) |> Repo.insert() do
      {:ok, entry} ->
        entry = Repo.preload(entry, [:game, :player, :crash_issue])
        Phoenix.PubSub.broadcast(@pubsub, "feedback:all", {:new_feedback, entry})
        Phoenix.PubSub.broadcast(@pubsub, "feedback:#{game.id}", {:new_feedback, entry})
        Phoenix.PubSub.broadcast(@pubsub, "dashboard:all", {:metrics_tick, game.id})
        {:ok, entry}

      other ->
        other
    end
  end

  def list(game_id, opts \\ []) do
    game_id
    |> filtered_query(opts)
    |> order_by([f], desc: f.inserted_at)
    |> limit(^Keyword.get(opts, :limit, 50))
    |> preload([:player, :crash_issue, :merged_into])
    |> Repo.all()
  end

  def get_entry!(game_id, id) do
    Repo.one!(
      from f in Entry,
        where: f.game_id == ^game_id and f.id == ^id,
        preload: [:player, :crash_issue, :merged_into, :game]
    )
  end

  def get_entry(game_id, id) do
    Repo.one(
      from f in Entry,
        where: f.game_id == ^game_id and f.id == ^id,
        preload: [:player, :crash_issue, :merged_into, :game]
    )
  end

  def list_map_ids(game_id) do
    distinct_values(game_id, :map_id)
  end

  def list_app_versions(game_id) do
    distinct_values(game_id, :app_version)
  end

  def list_platforms(game_id) do
    distinct_values(game_id, :platform)
  end

  def list_recent(game_id \\ nil, limit \\ 6) do
    query =
      from f in Entry,
        where: is_nil(f.merged_into_id),
        order_by: [desc: f.inserted_at],
        limit: ^limit,
        preload: [:game, :player]

    query = if game_id, do: from(f in query, where: f.game_id == ^game_id), else: query
    Repo.all(query)
  end

  def unread_count(nil), do: 0

  def unread_count(game_id) do
    Repo.one(
      from f in Entry,
        where: f.game_id == ^game_id and is_nil(f.read_at) and is_nil(f.merged_into_id),
        select: count(f.id)
    ) || 0
  end

  def counts_by_kind_status(game_id \\ nil) do
    query =
      from f in Entry,
        where: is_nil(f.merged_into_id),
        group_by: [f.kind, f.status],
        select: {f.kind, f.status, count(f.id)}

    query = if game_id, do: from(f in query, where: f.game_id == ^game_id), else: query

    rows = Repo.all(query)

    Enum.reduce(Entry.kinds(), %{}, fn kind, acc ->
      statuses =
        Enum.reduce(Entry.statuses_for(kind), %{}, fn status, status_acc ->
          count =
            Enum.find_value(rows, 0, fn
              {^kind, ^status, n} -> n
              _ -> nil
            end)

          Map.put(status_acc, status, count)
        end)

      total = statuses |> Map.values() |> Enum.sum()
      Map.put(acc, kind, %{total: total, statuses: statuses})
    end)
  end

  def mark_read(%Entry{} = entry) do
    if entry.read_at do
      {:ok, entry}
    else
      entry
      |> Entry.triage_changeset(%{read_at: DateTime.utc_now(:second)})
      |> Repo.update()
      |> tap_broadcast()
    end
  end

  def update_triage(%Entry{} = entry, attrs) when is_map(attrs) do
    attrs = stringify(attrs)

    changes =
      %{}
      |> maybe_put_status(entry, attrs["status"])
      |> maybe_put_tags(attrs)
      |> maybe_put(:admin_note, blank_to_nil(attrs["admin_note"]))
      |> maybe_put(:severity, normalize_severity(attrs["severity"]))
      |> maybe_put(:read_at, attrs["read_at"])
      |> maybe_put_issue(attrs)

    entry
    |> Entry.triage_changeset(changes)
    |> Repo.update()
    |> tap_broadcast()
  end

  def bulk_update(game_id, ids, attrs) when is_list(ids) do
    ids = Enum.filter(ids, &is_binary/1)

    entries =
      Repo.all(from f in Entry, where: f.game_id == ^game_id and f.id in ^ids)

    results =
      Enum.map(entries, fn entry ->
        attrs = stringify(attrs)

        attrs =
          if attrs["status"] && attrs["status"] not in Entry.statuses_for(entry.kind) do
            Map.delete(attrs, "status")
          else
            attrs
          end

        attrs =
          if truthy?(attrs["mark_read"]) do
            Map.put(attrs, "read_at", DateTime.utc_now(:second))
          else
            attrs
          end

        attrs =
          case parse_tags(attrs["tags"]) do
            [] -> Map.delete(attrs, "tags")
            tags -> Map.put(attrs, "tags", (entry.tags || []) ++ tags)
          end

        update_triage(entry, attrs)
      end)

    {:ok, Enum.count(results, &match?({:ok, _}, &1))}
  end

  def convert_kind(%Entry{} = entry, kind) when kind in ["feedback", "bug", "idea", "rating"] do
    entry
    |> Entry.triage_changeset(%{
      kind: kind,
      status: Entry.default_status(kind),
      merged_into_id: nil
    })
    |> Repo.update()
    |> tap_broadcast()
  end

  def convert_kind(_entry, _kind), do: {:error, :invalid_kind}

  def plus_one(%Entry{kind: "idea"} = entry) do
    entry
    |> Entry.triage_changeset(%{plus_one_count: (entry.plus_one_count || 0) + 1})
    |> Repo.update()
    |> tap_broadcast()
  end

  def plus_one(_entry), do: {:error, :not_idea}

  def merge_idea(%Entry{kind: "idea"} = source, %Entry{kind: "idea"} = target)
      when source.id != target.id and source.game_id == target.game_id do
    Repo.transact(fn ->
      added = 1 + (source.plus_one_count || 0)

      {:ok, target} =
        target
        |> Entry.triage_changeset(%{plus_one_count: (target.plus_one_count || 0) + added})
        |> Repo.update()

      {:ok, source} =
        source
        |> Entry.triage_changeset(%{
          merged_into_id: target.id,
          status: "declined",
          read_at: source.read_at || DateTime.utc_now(:second)
        })
        |> Repo.update()

      {:ok, %{source: source, target: target}}
    end)
    |> tap_broadcast()
  end

  def merge_idea(_, _), do: {:error, :invalid_merge}

  def similar_ideas(entry, limit \\ 6)

  def similar_ideas(%Entry{kind: "idea"} = entry, limit) do
    needle = idea_needle(entry.body)

    query =
      from f in Entry,
        where:
          f.game_id == ^entry.game_id and f.kind == "idea" and f.id != ^entry.id and
            is_nil(f.merged_into_id),
        order_by: [desc: f.plus_one_count, desc: f.inserted_at],
        limit: ^limit,
        preload: [:player]

    query =
      if needle do
        like = "%#{needle}%"
        from f in query, where: ilike(f.body, ^like)
      else
        query
      end

    similar = Repo.all(query)

    if similar != [] or is_nil(needle) do
      similar
    else
      Repo.all(
        from f in Entry,
          where:
            f.game_id == ^entry.game_id and f.kind == "idea" and f.id != ^entry.id and
              is_nil(f.merged_into_id),
          order_by: [desc: f.plus_one_count, desc: f.inserted_at],
          limit: ^limit,
          preload: [:player]
      )
    end
  end

  def similar_ideas(_, _), do: []

  def merged_ideas(%Entry{} = entry) do
    Repo.all(
      from f in Entry,
        where: f.merged_into_id == ^entry.id,
        order_by: [desc: f.inserted_at],
        preload: [:player]
    )
  end

  def link_crash_issue(%Entry{} = entry, issue_id) when is_binary(issue_id) do
    issue = Crashes.get_issue!(entry.game_id, issue_id)

    entry
    |> Entry.triage_changeset(%{crash_issue_id: issue.id})
    |> Repo.update()
    |> tap_broadcast()
  end

  def unlink_crash_issue(%Entry{} = entry) do
    entry
    |> Entry.triage_changeset(%{crash_issue_id: nil})
    |> Repo.update()
    |> tap_broadcast()
  end

  def promote_to_crash_issue(%Entry{kind: "bug"} = entry) do
    title =
      (entry.body || entry.actual || "Player bug report")
      |> String.slice(0, 180)

    game = entry.game || Chronogame.Games.get_game!(entry.game_id)

    {:ok, issue} =
      Crashes.create_manual_issue(game, %{
        fingerprint: "feedback-bug:#{entry.id}",
        title: title,
        exception_type: "PlayerBugReport",
        culprit: entry.map_id || entry.attempt_id || "feedback",
        last_release: entry.app_version,
        last_platform: entry.platform
      })

    link_crash_issue(entry, issue.id)
  end

  def promote_to_crash_issue(_entry), do: {:error, :not_bug}

  def insights(game_id, opts \\ []) do
    days = Keyword.get(opts, :days, 30)
    since = DateTime.add(DateTime.utc_now(), -days * 86_400, :second)

    %{
      average: average_rating(game_id, since),
      over_time: rating_over_time(game_id, since),
      by_map: rating_by_field(game_id, since, :map_id),
      by_app_version: rating_by_field(game_id, since, :app_version)
    }
  end

  def context_bundle(%Entry{} = entry) do
    player = entry.player
    opted_out? = player && player.analytics_opt_out
    deleted? = player && player.anonymized_at

    hide_analytics? = opted_out? || deleted? || is_nil(player)

    session =
      if not hide_analytics? and is_binary(entry.session_id) do
        Repo.get_by(Session, game_id: entry.game_id, session_id: entry.session_id)
      end

    events =
      if hide_analytics? do
        []
      else
        events_around(entry)
      end

    attempt_events =
      if hide_analytics? or is_nil(entry.attempt_id) do
        []
      else
        attempt_events(entry)
      end

    replay? =
      not hide_analytics? and is_binary(entry.session_id) and
        Replays.session_has_replay?(entry.game_id, entry.session_id)

    replay_started_at =
      if replay?, do: Replays.session_replay_started_at(entry.game_id, entry.session_id)

    seek_ms = replay_seek_ms(entry, session, events, replay_started_at)

    %{
      player: player,
      opted_out?: opted_out? || false,
      deleted?: not is_nil(deleted?),
      hide_analytics?: hide_analytics?,
      session: session,
      events: events,
      attempt_events: attempt_events,
      replay?: replay?,
      seek_ms: seek_ms,
      seek_at: seek_at_iso(entry),
      screenshot_url: screenshot_url(entry.screenshot_key)
    }
  end

  def events_around(%Entry{} = entry) do
    at = entry.inserted_at || DateTime.utc_now()
    from_time = DateTime.add(at, -@event_window_seconds, :second)
    to_time = DateTime.add(at, @event_window_seconds, :second)

    query =
      from e in Event,
        where: e.game_id == ^entry.game_id and e.time >= ^from_time and e.time <= ^to_time,
        order_by: [asc: e.time],
        limit: 80

    query =
      cond do
        is_binary(entry.session_id) ->
          from e in query, where: e.session_id == ^entry.session_id

        entry.player_id ->
          from e in query, where: e.player_id == ^entry.player_id

        is_binary(entry.install_id) ->
          from e in query, where: e.install_id == ^entry.install_id

        true ->
          from e in query, where: false
      end

    Repo.all(query)
  end

  def attempt_events(%Entry{} = entry) do
    if is_binary(entry.attempt_id) do
      query =
        from e in Event,
          where:
            e.game_id == ^entry.game_id and
              fragment("?->>?", e.payload, "attempt_id") == ^entry.attempt_id,
          order_by: [asc: e.time],
          limit: 80

      query =
        cond do
          is_binary(entry.session_id) -> from e in query, where: e.session_id == ^entry.session_id
          entry.player_id -> from e in query, where: e.player_id == ^entry.player_id
          true -> query
        end

      Repo.all(query)
    else
      []
    end
  end

  def replay_seek_ms(%Entry{} = entry, session, events, replay_started_at \\ nil) do
    submitted = datetime_to_usec(entry.inserted_at)
    start = replay_started_at || session_start(session, events)

    cond do
      is_nil(submitted) or is_nil(start) ->
        0

      true ->
        offset = DateTime.diff(submitted, start, :millisecond)
        max(offset - @replay_lead_ms, 0)
    end
  end

  def delete_player_feedback(game_id, player_id, install_id) do
    entries =
      Repo.all(
        from f in Entry,
          where:
            f.game_id == ^game_id and
              (f.player_id == ^player_id or f.install_id == ^install_id)
      )

    Enum.each(entries, fn entry ->
      if entry.screenshot_key, do: Storage.delete(entry.screenshot_key)
    end)

    Repo.delete_all(
      from f in Entry,
        where:
          f.game_id == ^game_id and
            (f.player_id == ^player_id or f.install_id == ^install_id)
    )
  end

  def prepare_screenshot_upload(game, filename, content_type) do
    ext = filename |> Path.extname() |> String.downcase()
    ext = if ext in [".png", ".jpg", ".jpeg", ".webp", ".gif"], do: ext, else: ".bin"
    key = "feedback/#{game.slug}/#{Ecto.UUID.generate()}#{ext}"

    case Storage.presign_put(key, content_type: content_type || "application/octet-stream") do
      {:ok, upload} ->
        {:ok, Map.put(upload, :max_bytes, Storage.max_upload_bytes())}

      other ->
        other
    end
  end

  def screenshot_url(nil), do: nil

  def screenshot_url(key) do
    case Storage.adapter() do
      :s3 ->
        case Storage.presign_get(key) do
          {:ok, url} -> url
          _ -> nil
        end

      :local ->
        "/dashboard/files/" <> key

      _ ->
        nil
    end
  end

  defp filtered_query(game_id, opts) do
    query = from f in Entry, where: f.game_id == ^game_id

    query =
      if Keyword.get(opts, :include_merged, false) do
        query
      else
        from f in query, where: is_nil(f.merged_into_id)
      end

    query
    |> maybe_eq(:kind, Keyword.get(opts, :kind))
    |> maybe_eq(:status, Keyword.get(opts, :status))
    |> maybe_eq(:map_id, Keyword.get(opts, :map_id))
    |> maybe_eq(:app_version, Keyword.get(opts, :app_version))
    |> maybe_eq(:platform, Keyword.get(opts, :platform))
    |> maybe_rating(Keyword.get(opts, :rating))
    |> maybe_screenshot(Keyword.get(opts, :has_screenshot))
    |> maybe_search(Keyword.get(opts, :q) || Keyword.get(opts, :search))
    |> maybe_unread(Keyword.get(opts, :unread))
  end

  defp maybe_eq(query, _field, value) when value in [nil, "", "all"], do: query

  defp maybe_eq(query, field, value) do
    from f in query, where: field(f, ^field) == ^value
  end

  defp maybe_rating(query, value) when value in [nil, "", "all"], do: query

  defp maybe_rating(query, value) do
    case parse_rating(value) do
      nil -> query
      rating -> from f in query, where: f.rating == ^rating
    end
  end

  defp maybe_screenshot(query, value) when value in [true, "true", "yes", "1"] do
    from f in query, where: not is_nil(f.screenshot_key) and f.screenshot_key != ""
  end

  defp maybe_screenshot(query, value) when value in [false, "false", "no", "0"] do
    from f in query, where: is_nil(f.screenshot_key) or f.screenshot_key == ""
  end

  defp maybe_screenshot(query, _), do: query

  defp maybe_search(query, value) when value in [nil, ""], do: query

  defp maybe_search(query, value) do
    like = "%#{String.trim(to_string(value))}%"

    from f in query,
      where:
        ilike(f.body, ^like) or ilike(f.admin_note, ^like) or ilike(f.steps, ^like) or
          ilike(f.expected, ^like) or ilike(f.actual, ^like) or ilike(f.install_id, ^like) or
          ilike(f.map_id, ^like)
  end

  defp maybe_unread(query, value) when value in [true, "true", "1"] do
    from f in query, where: is_nil(f.read_at)
  end

  defp maybe_unread(query, _), do: query

  defp distinct_values(game_id, field) do
    Repo.all(
      from f in Entry,
        where: f.game_id == ^game_id and not is_nil(field(f, ^field)) and field(f, ^field) != "",
        distinct: true,
        order_by: [asc: field(f, ^field)],
        select: field(f, ^field)
    )
  end

  defp average_rating(game_id, since) do
    Repo.one(
      from f in Entry,
        where:
          f.game_id == ^game_id and not is_nil(f.rating) and f.inserted_at >= ^since and
            is_nil(f.merged_into_id),
        select: avg(f.rating)
    )
    |> decimal_to_float()
  end

  defp rating_over_time(game_id, since) do
    Repo.all(
      from f in Entry,
        where:
          f.game_id == ^game_id and not is_nil(f.rating) and f.inserted_at >= ^since and
            is_nil(f.merged_into_id),
        group_by: fragment("date_trunc('day', ?)", f.inserted_at),
        order_by: fragment("date_trunc('day', ?)", f.inserted_at),
        select: %{
          bucket: fragment("date_trunc('day', ?)", f.inserted_at),
          average: avg(f.rating),
          count: count(f.id)
        }
    )
    |> Enum.map(fn row ->
      %{row | average: decimal_to_float(row.average)}
    end)
  end

  defp rating_by_field(game_id, since, field) do
    Repo.all(
      from f in Entry,
        where:
          f.game_id == ^game_id and not is_nil(f.rating) and f.inserted_at >= ^since and
            is_nil(f.merged_into_id) and not is_nil(field(f, ^field)) and field(f, ^field) != "",
        group_by: field(f, ^field),
        order_by: [desc: count(f.id)],
        select: %{
          key: field(f, ^field),
          average: avg(f.rating),
          count: count(f.id)
        }
    )
    |> Enum.map(fn row -> %{row | average: decimal_to_float(row.average)} end)
  end

  defp seek_at_iso(%Entry{} = entry) do
    submitted = datetime_to_usec(entry.inserted_at) || DateTime.utc_now()
    submitted |> DateTime.add(-5, :second) |> DateTime.to_iso8601()
  end

  defp session_start(%Session{started_at: started_at}, _events) when not is_nil(started_at),
    do: started_at

  defp session_start(_session, events) do
    events |> List.first() |> then(&(&1 && &1.time))
  end

  defp datetime_to_usec(%DateTime{} = dt), do: dt
  defp datetime_to_usec(%NaiveDateTime{} = dt), do: DateTime.from_naive!(dt, "Etc/UTC")
  defp datetime_to_usec(_), do: nil

  defp extract_map_id(attrs, context) do
    blank_to_nil(
      attrs["map_id"] || attrs["map"] || context["map_id"] || context["map"] || context["level"]
    )
  end

  defp extract_id(attrs, context, keys) do
    Enum.find_value(keys, fn key ->
      blank_to_nil(attrs[key] || context[key])
    end)
  end

  defp extract_platform(attrs, context, player) do
    blank_to_nil(attrs["platform"] || context["platform"] || (player && player.platform))
  end

  defp normalize_kind(kind, rating, body) do
    kind = kind |> to_string_or_nil() |> then(&(&1 && String.downcase(&1)))

    cond do
      kind in Entry.kinds() -> kind
      is_integer(rating) and is_nil(body) -> "rating"
      true -> "feedback"
    end
  end

  defp normalize_severity(nil), do: nil
  defp normalize_severity(""), do: nil

  defp normalize_severity(value) do
    value = value |> to_string() |> String.downcase()
    if value in Entry.severities(), do: value, else: nil
  end

  defp maybe_put_status(changes, _entry, status) when status in [nil, ""], do: changes

  defp maybe_put_status(changes, entry, status) do
    if status in Entry.statuses_for(entry.kind) do
      Map.put(changes, :status, status)
    else
      changes
    end
  end

  defp maybe_put_tags(changes, attrs) do
    cond do
      Map.has_key?(attrs, "tags") -> Map.put(changes, :tags, parse_tags(attrs["tags"]))
      Map.has_key?(attrs, "tag") -> Map.put(changes, :tags, parse_tags(attrs["tag"]))
      true -> changes
    end
  end

  defp maybe_put_issue(changes, attrs) do
    cond do
      attrs["crash_issue_id"] in [nil, ""] and Map.has_key?(attrs, "crash_issue_id") ->
        Map.put(changes, :crash_issue_id, nil)

      is_binary(attrs["crash_issue_id"]) and attrs["crash_issue_id"] != "" ->
        Map.put(changes, :crash_issue_id, attrs["crash_issue_id"])

      true ->
        changes
    end
  end

  defp maybe_put(changes, _key, nil), do: changes
  defp maybe_put(changes, key, value), do: Map.put(changes, key, value)

  defp parse_tags(tags) when is_list(tags), do: tags

  defp parse_tags(tags) when is_binary(tags) do
    tags
    |> String.split([",", "\n"], trim: true)
    |> Enum.map(&String.trim/1)
  end

  defp parse_tags(_), do: []

  defp idea_needle(nil), do: nil

  defp idea_needle(body) do
    body
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9\s]/, " ")
    |> String.split()
    |> Enum.reject(&(String.length(&1) < 4))
    |> Enum.take(3)
    |> case do
      [] -> nil
      words -> Enum.join(words, "%")
    end
  end

  defp tap_broadcast({:ok, result}) do
    entry = broadcast_entry(result)
    {:ok, if(is_map(result) and Map.has_key?(result, :source), do: result, else: entry)}
  end

  defp tap_broadcast(other), do: other

  defp broadcast_entry(%Entry{} = entry) do
    entry = Repo.preload(entry, [:game, :player, :crash_issue, :merged_into], force: true)
    Phoenix.PubSub.broadcast(@pubsub, "feedback:#{entry.game_id}", {:feedback_updated, entry})
    Phoenix.PubSub.broadcast(@pubsub, "dashboard:all", {:metrics_tick, entry.game_id})
    entry
  end

  defp broadcast_entry(%{source: source, target: target} = result) do
    broadcast_entry(source)
    broadcast_entry(target)
    result
  end

  defp broadcast_entry(other), do: other

  defp stringify(map) do
    Map.new(map, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end

  defp stringify_context(map) when is_map(map), do: stringify(map)
  defp stringify_context(_), do: %{}

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil

  defp blank_to_nil(value),
    do: value |> to_string() |> String.trim() |> then(&if(&1 == "", do: nil, else: &1))

  defp to_string_or_nil(nil), do: nil
  defp to_string_or_nil(""), do: nil
  defp to_string_or_nil(value), do: to_string(value)

  defp parse_rating(nil), do: nil
  defp parse_rating(value) when is_integer(value), do: value

  defp parse_rating(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, _} -> n
      :error -> nil
    end
  end

  defp parse_rating(_), do: nil

  defp truthy?(value) when value in [true, "true", "1", 1, "on"], do: true
  defp truthy?(_), do: false

  defp decimal_to_float(nil), do: nil
  defp decimal_to_float(%Decimal{} = value), do: value |> Decimal.round(2) |> Decimal.to_float()
  defp decimal_to_float(value) when is_float(value), do: Float.round(value, 2)
  defp decimal_to_float(value) when is_integer(value), do: value * 1.0
  defp decimal_to_float(_), do: nil
end
