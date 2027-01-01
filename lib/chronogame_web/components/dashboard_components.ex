defmodule ChronogameWeb.DashboardComponents do
  use ChronogameWeb, :html

  attr :label, :string, required: true
  attr :value, :any, required: true
  attr :hint, :string, default: nil

  def stat_card(assigns) do
    ~H"""
    <div class="rounded-2xl border border-white/10 bg-white/5 p-4 shadow-lg">
      <p class="text-xs uppercase tracking-[0.2em] text-slate-400">{@label}</p>
      <p class="mt-2 text-3xl font-semibold text-white">{@value}</p>
      <p :if={@hint} class="mt-1 text-xs text-slate-500">{@hint}</p>
    </div>
    """
  end

  attr :series, :list, required: true
  attr :title, :string, required: true

  def bar_chart(assigns) do
    counts = Enum.map(assigns.series, &to_number(&1.count))
    max = if counts == [], do: 1, else: Enum.max(counts) |> max(1)
    assigns = assign(assigns, :max, max)

    ~H"""
    <div class="min-w-0 rounded-2xl border border-white/10 bg-white/5 p-4">
      <div class="mb-4 flex items-center justify-between">
        <h2 class="text-sm font-semibold text-slate-200">{@title}</h2>
      </div>
      <div class="flex h-40 min-w-0 items-end gap-1 overflow-hidden">
        <div :for={point <- @series} class="flex-1 flex flex-col items-center justify-end h-full">
          <div
            class="w-full rounded-t bg-cyan-400/80"
            style={"height: #{trunc(to_number(point.count) / @max * 100)}%"}
            title={"#{point.count}"}
          >
          </div>
        </div>
      </div>
      <p :if={@series == []} class="text-sm text-slate-500">No data yet.</p>
    </div>
    """
  end

  def format_dt(nil), do: "—"

  def format_dt(%DateTime{} = dt) do
    Calendar.strftime(dt, "%Y-%m-%d %H:%M:%S UTC")
  end

  def format_dt(%NaiveDateTime{} = dt) do
    Calendar.strftime(dt, "%Y-%m-%d %H:%M:%S")
  end

  def format_dt(other), do: to_string(other)

  def format_duration_ms(ms) when is_integer(ms) and ms >= 0 do
    seconds = div(ms, 1000)
    hours = div(seconds, 3600)
    minutes = div(rem(seconds, 3600), 60)
    secs = rem(seconds, 60)

    cond do
      hours > 0 -> "#{hours}h #{minutes}m #{secs}s"
      minutes > 0 -> "#{minutes}m #{secs}s"
      true -> "#{secs}s"
    end
  end

  def format_duration_ms(_), do: "—"

  def format_offset_ms(ms) when is_integer(ms) do
    seconds = ms / 1000
    :erlang.float_to_binary(seconds, decimals: 1) <> "s"
  end

  def format_offset_ms(_), do: "—"

  defp to_number(%Decimal{} = value), do: Decimal.to_float(value)
  defp to_number(value) when is_integer(value), do: value
  defp to_number(value) when is_float(value), do: value
  defp to_number(_), do: 0
end
