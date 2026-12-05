defmodule MarskalWeb.InboxPageControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Inertia.Testing
  import Marskal.AccountsFixtures

  alias Marskal.Tasks

  setup %{conn: conn} do
    user = user_fixture()
    %{conn: log_in_user(conn, user), user: user}
  end

  test "lists the inbox as an outline", %{conn: conn, user: user} do
    {:ok, plan} = Tasks.create_task(user, %{"title" => "Plan"}, command())

    {:ok, draft} =
      Tasks.create_task(user, %{"title" => "Draft", "parent_id" => plan.id}, command())

    {:ok, _filed} = Tasks.create_task(user, %{"title" => "Filed", "inbox" => false}, command())

    conn = get(conn, ~p"/next/inbox")

    assert inertia_component(conn) == "Inbox"
    props = inertia_props(conn)
    assert props.current == %{nav: "inbox"}
    assert [%{id: plan_id, inbox: true}, %{id: draft_id, parent_id: parent_id}] = props.tasks
    assert {plan_id, draft_id, parent_id} == {plan.id, draft.id, plan.id}
  end

  test "the add field puts a task last in the inbox, under the client's id", %{
    conn: conn,
    user: user
  } do
    {:ok, _first} = Tasks.create_task(user, %{"title" => "First"}, command())
    id = command()

    conn = post(conn, ~p"/next/inbox/tasks", %{task_id: id, title: "Last", command_id: command()})

    assert %{"tasks" => [%{"title" => "First"}, %{"id" => ^id, "inbox" => true}], "nav" => nav} =
             json_response(conn, 200)

    assert nav["inbox_count"] == 2
  end

  test "a blank title comes back as an error", %{conn: conn} do
    conn = post(conn, ~p"/next/inbox/tasks", %{title: "", command_id: command()})
    assert %{"errors" => %{"title" => _}} = json_response(conn, 422)
  end

  test "completes and places a task, each answered with fresh rows", %{conn: conn, user: user} do
    {:ok, plan} = Tasks.create_task(user, %{"title" => "Plan"}, command())
    {:ok, ship} = Tasks.create_task(user, %{"title" => "Ship"}, command())
    plan_id = plan.id

    conn =
      post(conn, ~p"/next/inbox/tasks/#{ship.id}/place", %{parent_id: plan.id, after_id: nil})

    assert %{"tasks" => [_, %{"parent_id" => ^plan_id}]} = json_response(conn, 200)

    conn = post(recycle(conn), ~p"/next/inbox/tasks/#{plan.id}/state", %{state: "done"})
    assert %{"tasks" => [], "nav" => %{"inbox_count" => 0}} = json_response(conn, 200)
  end

  test "another user's inbox is not listed, and its tasks cannot be changed", %{conn: conn} do
    other = user_fixture()
    {:ok, theirs} = Tasks.create_task(other, %{"title" => "Theirs"}, command())

    assert inertia_props(get(conn, ~p"/next/inbox")).tasks == []

    conn = post(conn, ~p"/next/inbox/tasks/#{theirs.id}/state", %{state: "done"})
    assert %{"errors" => _} = json_response(conn, 422)

    conn = post(recycle(conn), ~p"/next/inbox/tasks/#{theirs.id}/place", %{parent_id: nil})
    assert %{"errors" => %{"place" => _}} = json_response(conn, 422)

    # Nor can a task be added under theirs.
    conn =
      post(recycle(conn), ~p"/next/inbox/tasks", %{
        task_id: command(),
        title: "Mine",
        parent_id: theirs.id,
        command_id: command()
      })

    assert %{"errors" => _} = json_response(conn, 422)
    assert Tasks.get_task(other, theirs.id).state == :to_do
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
