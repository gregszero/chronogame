defmodule ChronogameWeb.AdminLive.Login do
  use ChronogameWeb, :live_view

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-[#0b1020] text-slate-100 flex items-center justify-center px-4">
      <div class="w-full max-w-md rounded-3xl border border-white/10 bg-white/5 p-8 shadow-2xl backdrop-blur">
        <p
          :if={Phoenix.Flash.get(@flash, :error)}
          class="mb-4 rounded-xl bg-rose-500/20 px-3 py-2 text-sm text-rose-100"
        >
          {Phoenix.Flash.get(@flash, :error)}
        </p>
        <p
          :if={Phoenix.Flash.get(@flash, :info)}
          class="mb-4 rounded-xl bg-cyan-500/20 px-3 py-2 text-sm text-cyan-100"
        >
          {Phoenix.Flash.get(@flash, :info)}
        </p>
        <div class="mb-8">
          <p class="text-xs uppercase tracking-[0.3em] text-cyan-300">Chronogame</p>
          <h1 class="mt-2 text-3xl font-semibold">Admin sign in</h1>
          <p class="mt-2 text-sm text-slate-400">
            Dashboard access is limited to operators. There is no public registration.
          </p>
        </div>

        <.form
          :let={f}
          for={@form}
          id="login_form_password"
          action={~p"/admins/log-in"}
          phx-submit="submit_password"
          phx-trigger-action={@trigger_submit}
          class="space-y-4"
        >
          <.input field={f[:email]} type="email" label="Email" autocomplete="username" required />
          <.input
            field={@form[:password]}
            type="password"
            label="Password"
            autocomplete="current-password"
            required
          />
          <label class="flex items-center gap-2 text-sm text-slate-300">
            <input
              type="checkbox"
              name={@form[:remember_me].name}
              value="true"
              class="rounded border-white/20 bg-transparent"
            /> Keep me signed in
          </label>
          <button class="w-full rounded-xl bg-cyan-400 px-4 py-3 font-semibold text-slate-950 hover:bg-cyan-300 transition">
            Sign in
          </button>
        </.form>
      </div>
    </div>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    email = Phoenix.Flash.get(socket.assigns.flash, :email)
    form = to_form(%{"email" => email, "remember_me" => "false"}, as: "admin")
    {:ok, assign(socket, form: form, trigger_submit: false, page_title: "Sign in")}
  end

  @impl true
  def handle_event("submit_password", _params, socket) do
    {:noreply, assign(socket, :trigger_submit, true)}
  end
end
