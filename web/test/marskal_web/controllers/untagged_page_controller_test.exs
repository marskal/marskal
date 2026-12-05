defmodule MarskalWeb.UntaggedPageControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Inertia.Testing
  import Marskal.AccountsFixtures

  alias Marskal.Projects
  alias Marskal.Tags
  alias Marskal.Tasks

  setup %{conn: conn} do
    user = user_fixture()
    %{conn: log_in_user(conn, user), user: user}
  end

  test "lists to-do tasks with no tags, their own or their project's, newest first",
       %{conn: conn, user: user} do
    {:ok, tag} = Tags.create_tag(user, %{"name" => "Home"}, command())
    {:ok, _bare} = Tasks.create_task(user, %{"title" => "Bare"}, command())
    {:ok, inbox} = Tasks.create_task(user, %{"title" => "Captured", "inbox" => true}, command())
    {:ok, tagged} = Tasks.create_task(user, %{"title" => "Tagged"}, command())
    {:ok, _} = Tags.tag_task(user, tagged.id, tag.id, command())

    {:ok, project} = Projects.create_project(user, %{"title" => "Fence"}, command())
    {:ok, _} = Tags.tag_project(user, project.id, tag.id, command())

    {:ok, _} =
      Tasks.create_task(user, %{"title" => "Paint", "project_id" => project.id}, command())

    conn = get(conn, ~p"/next/tags/untagged")

    assert inertia_component(conn) == "Tags/Untagged"
    props = inertia_props(conn)
    assert props.current == %{nav: "untagged", id: nil}
    assert [%{title: "Captured", inbox: true}, %{title: "Bare"}] = props.tasks
    assert hd(props.tasks).id == inbox.id
  end

  test "checks off and flags a task, answering with the list and the sidebar",
       %{conn: conn, user: user} do
    {:ok, task} = Tasks.create_task(user, %{"title" => "Bare"}, command())

    conn = post(conn, ~p"/next/tags/untagged/tasks/#{task.id}/flag", %{flagged: true})
    assert %{"tasks" => [%{"own_flag" => true}], "nav" => _} = json_response(conn, 200)

    conn = post(recycle(conn), ~p"/next/tags/untagged/tasks/#{task.id}/state", %{state: "done"})
    assert %{"tasks" => []} = json_response(conn, 200)
    assert Tasks.get_task(user, task.id).state == :done
  end

  test "another user's task is neither listed nor changed", %{conn: conn} do
    other = user_fixture()
    {:ok, secret} = Tasks.create_task(other, %{"title" => "Secret"}, command())

    assert inertia_props(get(conn, ~p"/next/tags/untagged")).tasks == []

    conn = post(conn, ~p"/next/tags/untagged/tasks/#{secret.id}/state", %{state: "done"})
    assert %{"errors" => _} = json_response(conn, 422)
    assert Tasks.get_task(other, secret.id).state == :to_do
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
