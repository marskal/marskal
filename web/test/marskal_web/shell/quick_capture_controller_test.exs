defmodule MarskalWeb.Shell.QuickCaptureControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Marskal.AccountsFixtures

  alias Marskal.Tasks

  setup %{conn: conn} do
    user = user_fixture()
    %{conn: log_in_user(conn, user), user: user}
  end

  test "adds a task to the inbox and answers the sidebar's props", %{conn: conn, user: user} do
    conn =
      post(conn, ~p"/next/shell/quick-capture", %{title: "Call the bank", command_id: command()})

    assert %{"nav" => %{"inbox_count" => 1}} = json_response(conn, 200)
    assert [%{title: "Call the bank", inbox: true, project_id: nil}] = Tasks.list_inbox(user)
  end

  test "the same command sent twice adds one task", %{conn: conn, user: user} do
    id = command()
    post(conn, ~p"/next/shell/quick-capture", %{title: "Once", command_id: id})
    post(recycle(conn), ~p"/next/shell/quick-capture", %{title: "Once", command_id: id})

    assert [%{title: "Once"}] = Tasks.list_inbox(user)
  end

  test "a blank title is refused by field", %{conn: conn, user: user} do
    conn = post(conn, ~p"/next/shell/quick-capture", %{title: " ", command_id: command()})

    assert %{"errors" => %{"title" => _}} = json_response(conn, 422)
    assert Tasks.list_inbox(user) == []
  end

  test "adds to the signed-in user's inbox only", %{conn: conn, user: user} do
    other = user_fixture()
    post(conn, ~p"/next/shell/quick-capture", %{title: "Mine", command_id: command()})

    assert [_] = Tasks.list_inbox(user)
    assert Tasks.list_inbox(other) == []
  end

  test "needs a signed-in user" do
    conn = post(build_conn(), ~p"/next/shell/quick-capture", %{title: "X", command_id: command()})
    assert redirected_to(conn) =~ "/users/log-in"
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
