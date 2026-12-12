defmodule MarskalWeb.OpenPageControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Inertia.Testing
  import Marskal.AccountsFixtures

  alias Marskal.Accounts
  alias Marskal.Projects
  alias Marskal.Tasks

  setup %{conn: conn} do
    user = user_fixture()
    %{conn: log_in_user(conn, user), user: user}
  end

  describe "open" do
    test "lists the open stream, subtasks under their parents", %{conn: conn, user: user} do
      {:ok, plan} = Tasks.create_task(user, %{"title" => "Plan", "inbox" => false}, command())

      {:ok, draft} =
        Tasks.create_task(user, %{"title" => "Draft", "parent_id" => plan.id}, command())

      {:ok, _captured} = Tasks.create_task(user, %{"title" => "Captured"}, command())

      conn = get(conn, ~p"/next/open")

      assert inertia_component(conn) == "Open"
      props = inertia_props(conn)
      assert props.current == %{nav: "open"}
      assert [%{id: plan_id}, %{id: draft_id, parent_id: parent_id}] = props.tasks
      assert {plan_id, draft_id, parent_id} == {plan.id, draft.id, plan.id}
    end

    test "done tasks show only when the browser shows them", %{conn: conn, user: user} do
      {:ok, task} = Tasks.create_task(user, %{"title" => "Plan", "inbox" => false}, command())
      {:ok, _} = Tasks.complete_task(user, task.id, command())

      assert inertia_props(get(conn, ~p"/next/open")).tasks == []

      conn = conn |> put_req_cookie("marskal_visibility", "done") |> get(~p"/next/open")
      assert [%{title: "Plan", state: :done}] = inertia_props(conn).tasks
    end

    test "completes a task, answered with the fresh rows and the sidebar", %{
      conn: conn,
      user: user
    } do
      {:ok, task} = Tasks.create_task(user, %{"title" => "Plan", "inbox" => false}, command())

      conn = post(conn, ~p"/next/open/tasks/#{task.id}/state", %{state: "done"})

      assert %{"tasks" => [], "nav" => %{"inbox_count" => 0}} = json_response(conn, 200)
      assert Tasks.get_task(user, task.id).state == :done
    end

    test "the rows are live on the user's changes channel", %{conn: conn, user: user} do
      conn = get(conn, ~p"/next/open")
      channel = %{"name" => "changes:#{user.id}", "type" => "public"}

      assert %{"tasks" => %{"listeners" => [%{"channel" => ^channel, "events" => events}]}} =
               inertia_live_props(conn)

      assert "task" in events
    end
  end

  describe "flagged" do
    test "lists flagged tasks flat, the inbox's too, and a flagged project's", %{
      conn: conn,
      user: user
    } do
      {:ok, project} =
        Projects.create_project(user, %{"title" => "Launch", "flagged" => true}, command())

      {:ok, parent} =
        Tasks.create_task(user, %{"title" => "Parent", "flagged" => true}, command())

      {:ok, _child} =
        Tasks.create_task(user, %{"title" => "Child", "parent_id" => parent.id}, command())

      {:ok, _} =
        Tasks.create_task(user, %{"title" => "Ship", "project_id" => project.id}, command())

      {:ok, _} = Tasks.create_task(user, %{"title" => "Plain", "inbox" => false}, command())

      conn = get(conn, ~p"/next/flagged")

      assert inertia_component(conn) == "Open"
      props = inertia_props(conn)
      assert props.current == %{nav: "flagged"}
      titles = props.tasks |> Enum.map(& &1.title) |> Enum.sort()
      assert titles == ["Parent", "Ship"]
      assert Enum.find(props.tasks, &(&1.title == "Parent")).inbox
      ship = Enum.find(props.tasks, &(&1.title == "Ship"))
      assert ship.flagged and not ship.own_flag
    end

    test "unflagging a task takes it off the list", %{conn: conn, user: user} do
      {:ok, task} = Tasks.create_task(user, %{"title" => "Plan", "flagged" => true}, command())

      conn = post(conn, ~p"/next/flagged/tasks/#{task.id}/flag", %{flagged: false})

      assert %{"tasks" => []} = json_response(conn, 200)
      refute Tasks.get_task(user, task.id).flagged
    end
  end

  describe "user isolation" do
    test "another user's tasks are not listed, and cannot be changed", %{conn: conn} do
      other = user_fixture()

      {:ok, theirs} =
        Tasks.create_task(
          other,
          %{"title" => "Theirs", "inbox" => false, "flagged" => true},
          command()
        )

      assert inertia_props(get(conn, ~p"/next/open")).tasks == []
      assert inertia_props(get(conn, ~p"/next/flagged")).tasks == []

      conn = post(conn, ~p"/next/open/tasks/#{theirs.id}/state", %{state: "done"})

      assert %{"errors" => %{"message" => "That task is not available."}} =
               json_response(conn, 422)

      conn = post(recycle(conn), ~p"/next/flagged/tasks/#{theirs.id}/flag", %{flagged: false})
      assert %{"errors" => %{"message" => _}} = json_response(conn, 422)

      assert Tasks.get_task(other, theirs.id).state == :to_do
      assert Tasks.get_task(other, theirs.id).flagged
    end
  end

  describe "home" do
    test "/next goes to the open tasks, or the home view", %{conn: conn, user: user} do
      assert redirected_to(get(conn, ~p"/next")) == ~p"/next/open"

      {:ok, _} = Accounts.update_preferences(user, %{home_view: :agenda}, command())
      assert redirected_to(get(conn, ~p"/next")) == ~p"/next/agenda"
    end
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
