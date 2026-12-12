defmodule MarskalWeb.AppShellLiveTest do
  # The slim header around the LiveView pages (MarskalWeb.Layouts.app/1).
  use MarskalWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Marskal.AccountsFixtures

  test "the logo opens the home view", %{conn: conn} do
    user = user_fixture()

    {:ok, _} =
      Marskal.Accounts.update_preferences(
        user,
        %{home_view: :flagged},
        Ecto.UUID.generate(version: 7)
      )

    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/users/settings")
    assert has_element?(view, ~s(.app-header__brand a[href="/flagged"]))
  end

  test "the header holds the account links, and no task shell", %{conn: conn} do
    {:ok, view, _html} = live(log_in_user(conn, user_fixture()), ~p"/users/settings")

    assert has_element?(view, ~s|.app-header__account a[href="/users/settings"]|)
    assert has_element?(view, ~s|.app-header__account a[href="/users/log-out"]|)
    assert has_element?(view, "#theme-toggle")

    refute has_element?(view, "#sidebar")
    refute has_element?(view, ".app-inspector")
    refute has_element?(view, ".tab-bar")
    refute has_element?(view, ".app-header__menu")
  end

  test "the header marks the user with a badge, not their email", %{conn: conn} do
    user = user_fixture()
    accent = Marskal.Accents.pick(user.id)
    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/users/settings")

    assert has_element?(
             view,
             ~s|.app-header .user-badge[data-accent="#{accent}"][title="#{user.email}"] svg|
           )

    refute has_element?(view, ".app-header__account", user.email)

    {:ok, _} = Marskal.Accounts.update_user_name(user, %{name: "Ada Lovelace"})
    {:ok, view, _html} = live(log_in_user(conn, user), ~p"/users/settings")

    assert has_element?(
             view,
             ~s|.app-header .user-badge[data-accent="#{accent}"][title="Ada Lovelace (#{user.email})"]|,
             "AL"
           )
  end

  test "signed-out pages offer log in and register", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/users/log-in")

    assert has_element?(view, ~s|.app-header__account a[href="/users/register"]|)
    refute has_element?(view, ".user-badge")
  end
end
