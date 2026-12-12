defmodule MarskalWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use MarskalWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  import Inertia.HTML

  embed_templates "layouts/*"

  @doc """
  The layout of the LiveView pages: sign-in and account settings, imports,
  OAuth consent and device verification (ADR 0043). A slim header over the
  page: the logo, which goes to the user's home view, the theme toggle,
  and the account links. The pages people work in are Inertia, in the
  Svelte shell (`assets/svelte/shell/Shell.svelte`).

  ## Examples

      <Layouts.app flash={@flash} current_scope={@current_scope}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <div class="app">
      <header class="app-header">
        <div class="app-header__brand">
          <.link href={MarskalWeb.UserAuth.signed_in_path(@current_scope)}>
            <img src={~p"/images/icon.svg"} alt="" class="app-header__logo" />
            <span>Marskal</span>
          </.link>
        </div>
        <.theme_toggle />
        <div class="app-header__account">
          <%= if @current_scope && @current_scope.user do %>
            <.user_badge user={@current_scope.user} />
            <.link :if={@current_scope.user.superuser} href={~p"/dev/dashboard"}>Dashboard</.link>
            <.link href={~p"/users/settings"}>Settings</.link>
            <.link href={~p"/users/log-out"} method="delete">Log out</.link>
          <% else %>
            <.link href={~p"/users/log-in"}>Log in</.link>
            <.link href={~p"/users/register"}>Register</.link>
          <% end %>
        </div>
      </header>

      <div class="app-body">
        <div class="app-main-pane">
          <main class="app-main">
            {render_slot(@inner_block)}
          </main>
        </div>
      </div>
    </div>

    <.flash_group flash={@flash} />
    """
  end

  @doc """
  Light, dark, or the system's scheme, for this browser only. The root
  layout applies the saved choice before the page paints; this hook saves
  a new one and marks the pressed button.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div
      id="theme-toggle"
      class="theme-toggle"
      role="group"
      aria-label={gettext("Theme")}
      phx-hook=".ThemeToggle"
    >
      <button
        :for={
          {theme, label} <- [
            {"light", gettext("Light")},
            {"dark", gettext("Dark")},
            {"auto", gettext("Automatic")}
          ]
        }
        type="button"
        data-theme-choice={theme}
        aria-pressed={to_string(theme == "auto")}
        aria-label={label}
        title={label}
        phx-mounted={JS.ignore_attributes("aria-pressed")}
      >
        <Lucideicons.sun :if={theme == "light"} class="icon" />
        <Lucideicons.moon :if={theme == "dark"} class="icon" />
        <Lucideicons.sun_moon :if={theme == "auto"} class="icon" />
      </button>
    </div>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".ThemeToggle" extension="ts">
      import {ViewHook} from "phoenix_live_view"

      // Must match the script in root.html.heex. Automatic is no entry.
      const key = "marskal:theme"
      type Theme = "light" | "dark" | "auto"

      function stored(): Theme {
        try {
          const theme = localStorage.getItem(key)
          return theme === "light" || theme === "dark" ? theme : "auto"
        } catch {
          return "auto"
        }
      }

      function apply(theme: Theme) {
        if (theme === "auto") delete document.documentElement.dataset.theme
        else document.documentElement.dataset.theme = theme
      }

      export default class extends ViewHook {
        // Another tab's choice applies here too.
        onStorage = (event: StorageEvent) => {
          if (event.key !== key) return
          apply(stored())
          this.mark()
        }

        mounted() {
          this.mark()
          window.addEventListener("storage", this.onStorage)
          this.el.addEventListener("click", (event) => {
            if (!(event.target instanceof Element)) return
            const theme = event.target.closest<HTMLElement>("[data-theme-choice]")?.dataset.themeChoice
            if (theme !== "light" && theme !== "dark" && theme !== "auto") return
            try {
              if (theme === "auto") localStorage.removeItem(key)
              else localStorage.setItem(key, theme)
            } catch {
              // Private windows may refuse storage; the choice holds until reload.
            }
            apply(theme)
            this.mark()
          })
        }

        destroyed() {
          window.removeEventListener("storage", this.onStorage)
        }

        mark() {
          const current = document.documentElement.dataset.theme ?? "auto"
          for (const button of this.el.querySelectorAll<HTMLElement>("[data-theme-choice]")) {
            button.setAttribute("aria-pressed", String(button.dataset.themeChoice === current))
          }
        }
      }
    </script>
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("The connection to Marskal was lost.")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext(
          "Marskal is trying to reconnect. Until it does, changes you make here can't be saved."
        )}
        <Lucideicons.loader_circle class="icon icon-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <Lucideicons.loader_circle class="icon icon-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  The user's initials in a small round badge, or a person icon when they
  gave no name. Its color comes from the user's id (`Marskal.Accents`),
  so two people with the same initials still look different. The name and
  email are its tooltip and accessible name.
  """
  attr :user, Marskal.Accounts.User, required: true

  def user_badge(assigns) do
    assigns =
      assigns
      |> assign(:initials, Marskal.Accounts.User.initials(assigns.user))
      |> assign(:accent, Marskal.Accents.pick(assigns.user.id))

    ~H"""
    <span
      class="user-badge"
      data-accent={@accent}
      role="img"
      aria-label={badge_label(@user)}
      title={badge_label(@user)}
    >
      <%= if @initials do %>
        <span aria-hidden="true">{@initials}</span>
      <% else %>
        <Lucideicons.user class="icon" aria-hidden="true" />
      <% end %>
    </span>
    """
  end

  defp badge_label(%{name: nil, email: email}), do: email

  defp badge_label(%{name: name, email: email}),
    do: gettext("%{name} (%{email})", name: name, email: email)
end
