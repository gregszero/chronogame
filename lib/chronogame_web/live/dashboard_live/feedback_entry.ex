defmodule ChronogameWeb.DashboardLive.FeedbackEntry do
  use ChronogameWeb, :live_view
  import ChronogameWeb.DashboardComponents

  alias Chronogame.Analytics.Payload
  alias Chronogame.Crashes
  alias Chronogame.Feedback
  alias ChronogameWeb.SessionLinks

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case Feedback.get_entry(socket.assigns.current_game.id, id) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, "Feedback not found")
         |> push_navigate(to: ~p"/dashboard/games/#{socket.assigns.current_game.slug}/feedback")}

      entry ->
        {:ok, entry} = Feedback.mark_read(entry)
        {:ok, load(socket, entry)}
    end
  end

  @impl true
  def handle_event("save", params, socket) do
    {:ok, entry} = Feedback.update_triage(socket.assigns.entry, params)
    {:noreply, socket |> put_flash(:info, "Saved") |> load(entry)}
  end

  def handle_event("convert", %{"kind" => kind}, socket) do
    case Feedback.convert_kind(socket.assigns.entry, kind) do
      {:ok, entry} ->
        {:noreply, socket |> put_flash(:info, "Converted to #{kind}") |> load(entry)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not convert this entry")}
    end
  end

  def handle_event("plus_one", _params, socket) do
    {:ok, entry} = Feedback.plus_one(socket.assigns.entry)
    {:noreply, load(socket, entry)}
  end

  def handle_event("merge", %{"target_id" => target_id}, socket) do
    target = Feedback.get_entry!(socket.assigns.current_game.id, target_id)

    case Feedback.merge_idea(socket.assigns.entry, target) do
      {:ok, %{target: target}} ->
        {:noreply,
         socket
         |> put_flash(:info, "Merged into the selected idea")
         |> push_navigate(
           to: ~p"/dashboard/games/#{socket.assigns.current_game.slug}/feedback/#{target.id}"
         )}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not merge these ideas")}
    end
  end

  def handle_event("link_issue", %{"issue_id" => issue_id}, socket) do
    if issue_id in [nil, ""] do
      {:ok, entry} = Feedback.unlink_crash_issue(socket.assigns.entry)
      {:noreply, load(socket, entry)}
    else
      {:ok, entry} = Feedback.link_crash_issue(socket.assigns.entry, issue_id)
      {:noreply, socket |> put_flash(:info, "Linked crash issue") |> load(entry)}
    end
  end

  def handle_event("promote", _params, socket) do
    case Feedback.promote_to_crash_issue(socket.assigns.entry) do
      {:ok, entry} ->
        {:noreply, socket |> put_flash(:info, "Promoted to a crash issue") |> load(entry)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Only bugs can be promoted")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      games={@games}
      current_game={@current_game}
      game_scope={@game_scope}
      current_path={assigns[:current_path]}
      page_title={"#{kind_label(@entry.kind)} · #{@entry.status}"}
    >
      <div class="mb-4 flex flex-wrap items-center gap-2">
        <.link
          navigate={~p"/dashboard/games/#{@current_game.slug}/feedback?kind=#{@entry.kind}"}
          class="text-sm text-cyan-300 hover:underline"
        >
          Back to inbox
        </.link>
        <span class="rounded-full border border-white/10 px-3 py-1 text-xs text-slate-300">
          {kind_label(@entry.kind)}
        </span>
        <span class="rounded-full border border-white/10 px-3 py-1 text-xs text-slate-300">
          {status_label(@entry.status)}
        </span>
        <span :if={@entry.kind == "idea"} class="text-sm text-cyan-200">
          +{@entry.plus_one_count || 0}
        </span>
      </div>

      <div
        :if={@entry.merged_into}
        class="mb-4 rounded-2xl border border-amber-400/30 bg-amber-400/10 p-3 text-sm"
      >
        Merged into
        <.link
          navigate={~p"/dashboard/games/#{@current_game.slug}/feedback/#{@entry.merged_into.id}"}
          class="text-cyan-300"
        >
          {@entry.merged_into.body || "idea"}
        </.link>
      </div>

      <div class="grid gap-4 xl:grid-cols-[2fr_1fr]">
        <div class="space-y-4">
          <section
            :if={@entry.kind == "bug"}
            id="bug-device-panel"
            class="rounded-2xl border border-rose-400/20 bg-rose-400/5 p-4"
          >
            <h2 class="text-sm font-semibold">Replay and device</h2>
            <p class="mt-2 text-sm text-slate-300">
              {@entry.platform || device(@bundle, :platform)} · {@entry.app_version ||
                "unknown version"} · build {@entry.build ||
                "—"} · {(@bundle.player && @bundle.player.device_tier) || "unknown device"}
            </p>
            <.replay_link
              :if={@bundle.replay?}
              game={@current_game}
              session_id={@entry.session_id}
              seek_ms={@bundle.seek_ms}
              seek_at={@bundle.seek_at}
            />
            <p :if={!@bundle.replay?} class="mt-2 text-xs text-slate-500">
              No replay stored for this session.
            </p>
          </section>

          <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
            <div class="flex items-start justify-between gap-3">
              <div>
                <p class="text-xs uppercase tracking-[0.2em] text-slate-500">Player note</p>
                <p class="mt-2 text-lg text-slate-100">{@entry.body || "No comment"}</p>
              </div>
              <p class="text-2xl font-semibold text-cyan-300">{@entry.rating || "—"}</p>
            </div>
            <p class="mt-3 text-xs text-slate-500">{format_dt(@entry.inserted_at)}</p>
            <div :if={@entry.kind == "bug"} class="mt-4 grid gap-3 md:grid-cols-2">
              <div>
                <p class="text-xs text-slate-500">Steps</p>
                <p class="mt-1 whitespace-pre-wrap text-sm">{@entry.steps || "—"}</p>
              </div>
              <div>
                <p class="text-xs text-slate-500">Severity</p>
                <p class="mt-1 text-sm">{@entry.severity || "—"}</p>
              </div>
              <div>
                <p class="text-xs text-slate-500">Expected</p>
                <p class="mt-1 whitespace-pre-wrap text-sm">{@entry.expected || "—"}</p>
              </div>
              <div>
                <p class="text-xs text-slate-500">Actual</p>
                <p class="mt-1 whitespace-pre-wrap text-sm">{@entry.actual || "—"}</p>
              </div>
            </div>
          </section>

          <section
            :if={@bundle.screenshot_url}
            id="feedback-screenshot"
            class="rounded-2xl border border-white/10 bg-white/5 p-4"
          >
            <h2 class="text-sm font-semibold">Screenshot</h2>
            <a href={@bundle.screenshot_url} target="_blank" class="mt-3 block">
              <img
                src={@bundle.screenshot_url}
                alt="Player screenshot"
                class="max-h-[420px] rounded-xl border border-white/10"
              />
            </a>
          </section>

          <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
            <h2 class="text-sm font-semibold">Recent events around submission</h2>
            <p :if={@bundle.hide_analytics?} class="mt-3 text-sm text-slate-500">
              Analytics events and replays are hidden because this player opted out or was deleted.
            </p>
            <ol :if={!@bundle.hide_analytics?} id="feedback-events" class="mt-3 space-y-2">
              <li :for={event <- @bundle.events} class="border-l border-cyan-400/40 pl-3">
                <p class="text-sm text-cyan-300">{event.name}</p>
                <p class="text-xs text-slate-500">
                  {format_dt(event.time)} · {Payload.summarize(event)}
                </p>
              </li>
              <li :if={@bundle.events == []} class="text-sm text-slate-500">No nearby events.</li>
            </ol>
          </section>

          <section
            :if={@entry.attempt_id}
            id="attempt-events"
            class="rounded-2xl border border-white/10 bg-white/5 p-4"
          >
            <div class="flex items-center justify-between gap-3">
              <h2 class="text-sm font-semibold">Attempt {@entry.attempt_id}</h2>
              <.link
                :if={@entry.session_id && !@bundle.hide_analytics?}
                navigate={SessionLinks.path(@current_game.slug, @entry.session_id)}
                class="text-sm text-cyan-300"
              >
                Open session
              </.link>
            </div>
            <p :if={@bundle.hide_analytics?} class="mt-3 text-sm text-slate-500">
              Attempt events are hidden for opted-out players.
            </p>
            <ol :if={!@bundle.hide_analytics?} class="mt-3 space-y-2">
              <li :for={event <- @bundle.attempt_events} class="border-l border-emerald-400/40 pl-3">
                <p class="text-sm text-emerald-300">{event.name}</p>
                <p class="text-xs text-slate-500">
                  {format_dt(event.time)} · {Payload.summarize(event)}
                </p>
              </li>
              <li :if={@bundle.attempt_events == []} class="text-sm text-slate-500">
                No events stored for this attempt.
              </li>
            </ol>
          </section>
        </div>

        <div class="space-y-4">
          <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
            <h2 class="text-sm font-semibold">Device and app</h2>
            <dl class="mt-3 space-y-2 text-sm text-slate-300">
              <div>
                <dt class="text-slate-500">Install</dt>
                <dd>
                  <%= if @bundle.player do %>
                    <.link
                      navigate={
                        ~p"/dashboard/games/#{@current_game.slug}/players/#{@bundle.player.id}"
                      }
                      class="text-cyan-300"
                    >
                      {@bundle.player.install_id}
                    </.link>
                  <% else %>
                    {@entry.install_id || "anonymous"}
                  <% end %>
                </dd>
              </div>
              <div>
                <dt class="text-slate-500">Platform</dt><dd>
                  {@entry.platform || device(@bundle, :platform)}
                </dd>
              </div>
              <div>
                <dt class="text-slate-500">App version</dt><dd>{@entry.app_version || "—"}</dd>
              </div>
              <div>
                <dt class="text-slate-500">Build</dt><dd>{@entry.build || "—"}</dd>
              </div>
              <div>
                <dt class="text-slate-500">Device tier</dt><dd>{device(@bundle, :device_tier)}</dd>
              </div>
              <div>
                <dt class="text-slate-500">Locale</dt><dd>{device(@bundle, :locale)}</dd>
              </div>
              <div>
                <dt class="text-slate-500">Map</dt><dd>{@entry.map_id || "—"}</dd>
              </div>
              <div>
                <dt class="text-slate-500">Session</dt>
                <dd>
                  <%= if @entry.session_id && !@bundle.hide_analytics? do %>
                    <.link
                      navigate={SessionLinks.path(@current_game.slug, @entry.session_id)}
                      class="text-cyan-300"
                    >
                      {@entry.session_id}
                    </.link>
                  <% else %>
                    {@entry.session_id || "—"}
                  <% end %>
                </dd>
              </div>
              <div>
                <dt class="text-slate-500">Attempt</dt><dd>{@entry.attempt_id || "—"}</dd>
              </div>
            </dl>
            <.replay_link
              :if={@bundle.replay? && @entry.kind != "bug"}
              game={@current_game}
              session_id={@entry.session_id}
              seek_ms={@bundle.seek_ms}
              seek_at={@bundle.seek_at}
            />
          </section>

          <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
            <h2 class="text-sm font-semibold">Triage</h2>
            <form id="feedback-triage" phx-submit="save" class="mt-3 space-y-3">
              <label class="block text-xs text-slate-400">
                Status
                <select
                  name="status"
                  class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
                >
                  <option
                    :for={status <- Feedback.statuses_for(@entry.kind)}
                    value={status}
                    selected={@entry.status == status}
                  >
                    {status_label(status)}
                  </option>
                </select>
              </label>
              <label :if={@entry.kind == "bug"} class="block text-xs text-slate-400">
                Severity
                <select
                  name="severity"
                  class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
                >
                  <option value="">Unset</option>
                  <option
                    :for={severity <- Feedback.severities()}
                    value={severity}
                    selected={@entry.severity == severity}
                  >
                    {severity}
                  </option>
                </select>
              </label>
              <label class="block text-xs text-slate-400">
                Tags
                <input
                  type="text"
                  name="tags"
                  value={Enum.join(@entry.tags || [], ", ")}
                  class="mt-1 w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
                />
              </label>
              <.input
                type="textarea"
                name="admin_note"
                id="feedback-admin-note"
                label="Internal note"
                value={@entry.admin_note}
                class="w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm text-slate-100"
              />
              <button
                type="submit"
                class="rounded-xl bg-cyan-400 px-3 py-2 text-sm font-semibold text-slate-950 transition hover:bg-cyan-300"
              >
                Save triage
              </button>
            </form>
          </section>

          <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
            <h2 class="text-sm font-semibold">Convert type</h2>
            <div class="mt-3 flex flex-wrap gap-2">
              <button
                :for={kind <- Feedback.kinds()}
                :if={kind != @entry.kind}
                id={"convert-#{kind}"}
                phx-click="convert"
                phx-value-kind={kind}
                class="rounded-xl border border-white/10 px-3 py-2 text-sm hover:bg-white/5"
              >
                {kind_label(kind)}
              </button>
            </div>
          </section>

          <section class="rounded-2xl border border-white/10 bg-white/5 p-4">
            <h2 class="text-sm font-semibold">Crash issue</h2>
            <p :if={@entry.crash_issue} class="mt-2 text-sm">
              <.link
                navigate={~p"/dashboard/games/#{@current_game.slug}/issues/#{@entry.crash_issue.id}"}
                class="text-cyan-300"
              >
                {@entry.crash_issue.title}
              </.link>
            </p>
            <form id="link-crash-issue" phx-submit="link_issue" class="mt-3 space-y-2">
              <select
                name="issue_id"
                class="w-full rounded-xl border border-white/10 bg-white/5 px-3 py-2 text-sm"
              >
                <option value="">No linked issue</option>
                <option
                  :for={issue <- @issues}
                  value={issue.id}
                  selected={@entry.crash_issue_id == issue.id}
                >
                  {issue.title}
                </option>
              </select>
              <button type="submit" class="rounded-xl bg-white/10 px-3 py-2 text-sm">Link issue</button>
            </form>
            <button
              :if={@entry.kind == "bug"}
              id="promote-bug"
              phx-click="promote"
              class="mt-3 rounded-xl bg-rose-400/90 px-3 py-2 text-sm font-semibold text-slate-950"
            >
              Promote to crash issue
            </button>
          </section>

          <section
            :if={@entry.kind == "idea"}
            class="rounded-2xl border border-white/10 bg-white/5 p-4"
          >
            <div class="flex items-center justify-between">
              <h2 class="text-sm font-semibold">Idea grouping</h2>
              <button
                id="idea-plus-one"
                phx-click="plus_one"
                class="rounded-xl bg-white/10 px-3 py-1 text-sm"
              >
                +1
              </button>
            </div>
            <ul class="mt-3 space-y-2 text-sm">
              <li :for={idea <- @similar}>
                <p class="text-slate-200">{idea.body || "No comment"}</p>
                <button
                  id={"merge-#{idea.id}"}
                  phx-click="merge"
                  phx-value-target_id={idea.id}
                  class="mt-1 text-xs text-cyan-300"
                >
                  Merge this idea into that one
                </button>
              </li>
              <li :if={@similar == []} class="text-slate-500">No other open ideas to merge.</li>
            </ul>
            <div :if={@merged != []} class="mt-4">
              <p class="text-xs uppercase tracking-[0.2em] text-slate-500">Merged duplicates</p>
              <ul class="mt-2 space-y-1 text-sm text-slate-400">
                <li :for={idea <- @merged}>{idea.body || "No comment"}</li>
              </ul>
            </div>
          </section>
        </div>
      </div>
    </Layouts.app>
    """
  end

  attr :game, :map, required: true
  attr :session_id, :string, required: true
  attr :seek_ms, :integer, required: true
  attr :seek_at, :string, required: true

  defp replay_link(assigns) do
    ~H"""
    <.link
      id="open-replay"
      navigate={"#{SessionLinks.path(@game.slug, @session_id)}?t=#{@seek_ms}&at=#{@seek_at}"}
      class="mt-3 inline-flex rounded-xl bg-cyan-400 px-3 py-2 text-sm font-semibold text-slate-950 transition hover:bg-cyan-300"
    >
      Open replay at this moment
    </.link>
    """
  end

  defp load(socket, entry) do
    entry = Feedback.get_entry!(socket.assigns.current_game.id, entry.id)

    assign(socket,
      entry: entry,
      bundle: Feedback.context_bundle(entry),
      issues: Crashes.list_issues(socket.assigns.current_game.id, status: "all", limit: 50),
      similar: Feedback.similar_ideas(entry),
      merged: Feedback.merged_ideas(entry)
    )
  end

  defp device(%{player: nil}, _field), do: "—"
  defp device(%{player: player}, field), do: Map.get(player, field) || "—"

  defp kind_label("bug"), do: "Bug"
  defp kind_label("idea"), do: "Idea"
  defp kind_label("rating"), do: "Rating"
  defp kind_label(_), do: "Feedback"

  defp status_label(status) do
    status
    |> to_string()
    |> String.replace("_", " ")
    |> String.capitalize()
  end
end
