defmodule MarskalWeb.UserLive.Settings do
  @moduledoc """
  What to call the user, and how the app behaves for them (ADR 0023). Email, password, and
  devices are on `MarskalWeb.UserLive.Security`, behind a recent login.
  """
  use MarskalWeb, :live_view

  alias Marskal.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      inspector={assigns[:inspector]}
      nav={assigns[:nav]}
      change_version={assigns[:change_version] || 0}
      visibility={assigns[:visibility]}
    >
      <MarskalWeb.SettingsComponents.page current={:preferences}>
        <section id="profile">
          <h2>{gettext("You")}</h2>
          <.form for={@name_form} id="name_form" phx-submit="update_name">
            <.input
              field={@name_form[:name]}
              type="text"
              label={gettext("Name")}
              autocomplete="name"
              maxlength="100"
            />
            <p class="hint">
              {gettext(
                "What to call you. Its initials mark you in the header; without a name, an icon does."
              )}
            </p>
            <div class="actions">
              <.button variant="primary" phx-disable-with={gettext("Saving...")}>
                {gettext("Save name")}
              </.button>
            </div>
          </.form>
        </section>
        <.form for={@preferences_form} id="preferences_form" phx-change="update_preferences">
          <section id="preferences-dates">
            <h2>{gettext("Calendar")}</h2>
            <.input
              field={@preferences_form[:week_start]}
              type="select"
              label={gettext("Week starts on")}
              options={[{gettext("Monday"), 1}, {gettext("Saturday"), 6}, {gettext("Sunday"), 7}]}
            />
            <p class="hint">
              {gettext("Repeats every few weeks keep the day they were made with.")}
            </p>
            <.input
              field={@preferences_form[:locale]}
              type="select"
              label={gettext("Dates and times")}
              options={locale_options(@current_scope.user)}
            />
            <p class="hint">
              {gettext("The order of day and month, and the clock, as in the region you pick.")}
            </p>
          </section>
          <section id="preferences-review">
            <h2>{gettext("Review")}</h2>
            <MarskalWeb.ReviewIntervals.picker
              id="preferences-review-interval"
              name="preferences[default_review_interval]"
              count_name="preferences[default_review_interval_count]"
              label={gettext("New projects are reviewed")}
              interval={@preferences.default_review_interval}
              unit={@review_unit}
              count={@review_count}
              error={@review_error}
            />
            <p class="hint">
              {gettext(
                "Projects you make from now on take this. Each project can have its own in its inspector."
              )}
            </p>
          </section>
          <section id="preferences-email">
            <h2>{gettext("Email")}</h2>
            <.input
              field={@preferences_form[:agenda_email]}
              type="checkbox"
              label={gettext("Email me my agenda each day")}
            />
            <.input
              field={@preferences_form[:agenda_email_at]}
              type="time"
              step="900"
              value={clock_value(@preferences_form[:agenda_email_at].value)}
              label={gettext("Send it at")}
              disabled={!@preferences.agenda_email}
              phx-hook=".QuarterHour"
            />
            <script :type={Phoenix.LiveView.ColocatedHook} name=".QuarterHour" extension="ts">
              import {ViewHook} from "phoenix_live_view"

              // The agenda email goes out on a quarter hour (ADR 0042), and
              // a browser may take any minute. On leaving the field, a time
              // between moves back to its quarter, as the server saves it, and
              // the change is sent; the page does not redraw a focused field.
              export default class extends ViewHook<HTMLInputElement> {
                mounted() {
                  this.el.addEventListener("blur", () => {
                    const match = /^(\d{2}):(\d{2})/.exec(this.el.value)
                    if (!match) return
                    const minute = String(Math.floor(Number(match[2]) / 15) * 15).padStart(2, "0")
                    const rounded = `${match[1]}:${minute}`
                    if (rounded === this.el.value) return
                    this.el.value = rounded
                    this.el.dispatchEvent(new Event("input", {bubbles: true}))
                  })
                }
              }
            </script>
            <p class="hint">
              {gettext("Time rounded to 15 minute intervals.")}
            </p>
            <p class="hint">
              {gettext(
                "What is due, overdue, and planned that day. A day with nothing on it sends nothing."
              )}
            </p>
          </section>
          <section id="preferences-navigation">
            <h2>{gettext("Navigation")}</h2>
            <.input
              field={@preferences_form[:home_view]}
              type="select"
              label={gettext("Home view")}
              options={[
                {gettext("Inbox"), "inbox"},
                {gettext("Open tasks"), "open_tasks"},
                {gettext("Agenda"), "agenda"},
                {gettext("Flagged"), "flagged"}
              ]}
            />
            <p class="hint">
              {gettext("Select what view is “Home” – where you land when logging in.")}
            </p>
            <.input
              field={@preferences_form[:keymap]}
              type="select"
              label={gettext("Keymap")}
              options={[
                {gettext("Standard"), "standard"},
                {gettext("Vim-style"), "vim"}
              ]}
            />
            <p class="hint">
              {gettext(
                "Standard uses the arrow keys, Space to complete, Delete to drop, f to flag, and n for a new task. Vim-style adds j, k, x, dd, and others. Press ? on any page for the full list."
              )}
            </p>
          </section>
        </.form>
      </MarskalWeb.SettingsComponents.page>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user

    {:ok,
     socket
     |> assign(:page_title, gettext("Settings"))
     |> assign_preferences(Accounts.preferences(user))
     |> assign(:name_form, to_form(Accounts.change_user_name(user)))
     |> assign(review_unit: nil, review_count: nil, review_error: nil)}
  end

  @impl true
  def handle_event("update_name", %{"user" => params}, socket) do
    scope = socket.assigns.current_scope

    case Accounts.update_user_name(scope.user, Map.take(params, ["name"])) do
      {:ok, user} ->
        user = %{scope.user | name: user.name}

        {:noreply,
         socket
         |> assign(:current_scope, %{scope | user: user})
         |> assign(:name_form, to_form(Accounts.change_user_name(user)))
         |> put_flash(:info, gettext("Name saved."))}

      {:error, changeset} ->
        {:noreply, assign(socket, :name_form, to_form(changeset, action: :update))}
    end
  end

  def handle_event("update_preferences", %{"preferences" => params}, socket) do
    case review_params(params) do
      {:ok, params, socket_assigns} ->
        socket |> assign(socket_assigns) |> save(params)

      {:hold, socket_assigns} ->
        {:noreply, assign(socket, socket_assigns)}
    end
  end

  defp save(socket, params) do
    scope = socket.assigns.current_scope

    case Accounts.update_preferences(scope.user, params, Ecto.UUID.generate(version: 7)) do
      {:ok, preferences} ->
        Marskal.Cldr.put_locale(preferences.locale)

        {:noreply,
         socket
         |> assign(:current_scope, %{scope | user: %{scope.user | preferences: preferences}})
         |> assign_preferences(preferences)
         |> put_flash(:info, gettext("Preferences saved."))}

      {:error, changeset} ->
        {:noreply,
         assign(socket, :preferences_form, to_form(changeset, as: :preferences, action: :update))}
    end
  end

  # The review picker posts a unit and a number (ADR 0026). A number that
  # is empty or wrong holds the whole post until it reads.
  defp review_params(%{"default_review_interval" => unit} = params) do
    count = params["default_review_interval_count"]
    params = Map.delete(params, "default_review_interval_count")
    posted = %{review_unit: unit, review_count: count}

    case MarskalWeb.ReviewIntervals.read(unit, count) do
      {:ok, interval} ->
        {:ok, Map.put(params, "default_review_interval", interval),
         Map.put(posted, :review_error, nil)}

      :keep ->
        {:ok, Map.delete(params, "default_review_interval"),
         %{review_unit: nil, review_count: nil, review_error: nil}}

      :pending ->
        {:hold, Map.put(posted, :review_error, nil)}

      {:error, message} ->
        {:hold, Map.put(posted, :review_error, message)}
    end
  end

  defp review_params(params), do: {:ok, params, %{}}

  defp assign_preferences(socket, preferences) do
    socket
    |> assign(:preferences, preferences)
    |> assign(:preferences_form, preferences_form(preferences))
  end

  # Each region with now in its format, as an example.
  defp locale_options(user) do
    now = DateTime.shift_zone!(DateTime.utc_now(), Accounts.timezone(user))

    for {locale, region} <- Marskal.DateFormat.locales() do
      {"#{region}: #{Marskal.DateFormat.date_time(now, locale: locale)}", locale}
    end
  end

  # Hours and minutes: with seconds in the value, the browser shows them too.
  defp clock_value(%Time{} = time), do: time |> Time.to_iso8601() |> binary_part(0, 5)
  defp clock_value(value), do: value

  defp preferences_form(preferences),
    do: preferences |> Accounts.change_preferences() |> to_form(as: :preferences)
end
