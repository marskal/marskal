defmodule MarskalWeb.ProjectPageControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Inertia.Testing
  import Phoenix.ChannelTest
  import Marskal.AccountsFixtures

  alias Marskal.Projects
  alias Marskal.Tasks

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, project} = Projects.create_project(user, %{"title" => "Launch"}, command())
    %{conn: log_in_user(conn, user), user: user, project: project}
  end

  test "renders the project's outline as props", %{conn: conn, user: user, project: project} do
    {:ok, parent} =
      Tasks.create_task(user, %{"title" => "Plan", "project_id" => project.id}, command())

    {:ok, _child} =
      Tasks.create_task(
        user,
        %{"title" => "Draft", "parent_id" => parent.id, "project_id" => project.id},
        command()
      )

    conn = get(conn, ~p"/next/projects/#{project.id}")

    assert inertia_component(conn) == "Projects/Show"
    props = inertia_props(conn)
    assert props.project.title == "Launch"
    assert props.counts.total == 2
    assert "%{count} tasks" in props.text.plurals["1 task"]

    assert [%{title: "Plan", parent_id: nil}, %{title: "Draft", parent_id: parent_id}] =
             props.tasks

    assert parent_id == parent.id
  end

  test "adds a task under the client's id, then completes it; each answers with fresh props",
       %{conn: conn, user: user, project: project} do
    id = command()

    conn =
      post(conn, ~p"/next/projects/#{project.id}/tasks", %{
        task_id: id,
        title: "Ship",
        command_id: command()
      })

    assert %{"tasks" => [%{"id" => ^id, "title" => "Ship"}], "counts" => %{"to_do" => 1}} =
             json_response(conn, 200)

    conn =
      post(recycle(conn), ~p"/next/projects/#{project.id}/tasks/#{id}/state", %{state: "done"})

    assert %{"tasks" => [], "counts" => %{"done" => 1}} = json_response(conn, 200)
    assert Tasks.list_project_tasks(user, project.id) == []
  end

  test "places a task under another, then back to the top after it; each answers with fresh props",
       %{conn: conn, user: user, project: project} do
    {:ok, plan} =
      Tasks.create_task(user, %{"title" => "Plan", "project_id" => project.id}, command())

    {:ok, ship} =
      Tasks.create_task(user, %{"title" => "Ship", "project_id" => project.id}, command())

    plan_id = plan.id
    ship_id = ship.id

    conn =
      post(conn, ~p"/next/projects/#{project.id}/tasks/#{ship.id}/place", %{
        parent_id: plan.id,
        after_id: nil
      })

    assert %{
             "tasks" => [
               %{"id" => ^plan_id, "parent_id" => nil},
               %{"id" => ^ship_id, "parent_id" => ^plan_id}
             ]
           } = json_response(conn, 200)

    conn =
      post(recycle(conn), ~p"/next/projects/#{project.id}/tasks/#{ship.id}/place", %{
        parent_id: nil,
        after_id: plan.id
      })

    assert %{"tasks" => [%{"id" => ^plan_id}, %{"id" => ^ship_id, "parent_id" => nil}]} =
             json_response(conn, 200)
  end

  test "a task cannot go under its own subtask", %{conn: conn, user: user, project: project} do
    {:ok, plan} =
      Tasks.create_task(user, %{"title" => "Plan", "project_id" => project.id}, command())

    {:ok, draft} =
      Tasks.create_task(
        user,
        %{"title" => "Draft", "parent_id" => plan.id, "project_id" => project.id},
        command()
      )

    conn =
      post(conn, ~p"/next/projects/#{project.id}/tasks/#{plan.id}/place", %{
        parent_id: draft.id,
        after_id: nil
      })

    assert %{"errors" => %{"place" => _}} = json_response(conn, 422)
  end

  test "a blank title comes back as an error", %{conn: conn, project: project} do
    conn =
      post(conn, ~p"/next/projects/#{project.id}/tasks", %{title: "", command_id: command()})

    assert %{"errors" => %{"title" => _}} = json_response(conn, 422)
  end

  test "the props are live on the user's changes channel", %{
    conn: conn,
    user: user,
    project: project
  } do
    conn = get(conn, ~p"/next/projects/#{project.id}")
    channel = %{"name" => "changes:#{user.id}", "type" => "public"}

    assert %{"tasks" => %{"listeners" => [%{"channel" => ^channel, "events" => events}]}} =
             Inertia.Testing.inertia_live_props(conn)

    assert "task" in events
  end

  test "the changes channel pushes each change as its entity type, marked with its origin", %{
    user: user,
    project: project
  } do
    {:ok, _, _socket} =
      MarskalWeb.ChangesSocket
      |> socket("changes_socket:#{user.id}", %{user: user})
      |> subscribe_and_join(MarskalWeb.ChangesChannel, "changes:#{user.id}")

    {:ok, task} =
      Tasks.create_task(user, %{"title" => "Elsewhere", "project_id" => project.id}, command())

    task_id = task.id
    assert_push "task", %{"type" => "task", "id" => ^task_id} = payload, 1_000
    refute Map.has_key?(payload, "__inertia")

    {:ok, _} =
      Marskal.Changes.with_origin("page-1", fn ->
        Tasks.complete_task(user, task.id, command())
      end)

    assert_push "task", %{"id" => ^task_id, "__inertia" => %{"socketId" => "page-1"}}, 1_000
  end

  test "the changes channel refuses another user's topic", %{user: user} do
    other = user_fixture()

    assert {:error, %{reason: "unauthorized"}} =
             MarskalWeb.ChangesSocket
             |> socket("changes_socket:#{user.id}", %{user: user})
             |> subscribe_and_join(MarskalWeb.ChangesChannel, "changes:#{other.id}")
  end

  test "another user's project is not shown", %{conn: conn} do
    other = user_fixture()
    {:ok, theirs} = Projects.create_project(other, %{"title" => "Theirs"}, command())

    conn = get(conn, ~p"/next/projects/#{theirs.id}")
    assert redirected_to(conn) =~ "/"
  end

  describe "rows" do
    test "come in outline order, siblings by rank, with what the list shows", %{
      conn: conn,
      user: user,
      project: project
    } do
      {:ok, work} = Marskal.Tags.create_tag(user, %{"name" => "Work"}, command())
      {:ok, _} = Marskal.Tags.tag_project(user, project.id, work.id, command())

      {:ok, plan} =
        Tasks.create_task(
          user,
          %{
            "title" => "Plan",
            "project_id" => project.id,
            "flagged" => true,
            "due_at" => "2020-01-02T09:00:00Z"
          },
          command()
        )

      {:ok, ship} =
        Tasks.create_task(user, %{"title" => "Ship", "project_id" => project.id}, command())

      {:ok, draft} =
        Tasks.create_task(
          user,
          %{"title" => "Draft", "parent_id" => plan.id, "project_id" => project.id},
          command()
        )

      conn = get(conn, ~p"/next/projects/#{project.id}")
      [first, second, third] = inertia_props(conn).tasks

      assert first.id == plan.id
      assert first.own_flag and first.flagged
      assert first.due.overdue
      refute first.due.inherited
      assert [%{path: ["Work"], inherited: true}] = first.tags

      assert second.id == draft.id
      assert second.parent_id == plan.id
      assert second.due.inherited
      refute second.own_flag

      assert third.id == ship.id
      assert third.state == :to_do
      assert third.planned == nil
    end

    test "follow the browser's visibility: done tasks only when shown", %{
      conn: conn,
      user: user,
      project: project
    } do
      {:ok, task} =
        Tasks.create_task(user, %{"title" => "Plan", "project_id" => project.id}, command())

      {:ok, _} = Tasks.complete_task(user, task.id, command())

      assert inertia_props(get(conn, ~p"/next/projects/#{project.id}")).tasks == []

      conn =
        conn
        |> put_req_cookie("marskal_visibility", "done")
        |> get(~p"/next/projects/#{project.id}")

      assert [%{title: "Plan", state: :done}] = inertia_props(conn).tasks
    end

    test "the project's props: folder, review, and the page's place", %{
      conn: conn,
      user: user,
      project: project
    } do
      {:ok, folder} = Marskal.ProjectFolders.create_folder(user, %{"name" => "Work"}, command())

      {:ok, _} =
        Projects.update_project(
          user,
          project.id,
          %{project_folder_id: folder.id, next_review_on: ~D[2020-01-01]},
          command()
        )

      props = inertia_props(get(conn, ~p"/next/projects/#{project.id}?review=1"))

      assert props.current == %{nav: "project", id: project.id}
      assert props.project.folder == %{id: folder.id, name: "Work"}
      assert props.project.review.due
    end
  end

  describe "task writes" do
    setup %{user: user, project: project} do
      {:ok, plan} =
        Tasks.create_task(user, %{"title" => "Plan", "project_id" => project.id}, command())

      {:ok, ship} =
        Tasks.create_task(user, %{"title" => "Ship", "project_id" => project.id}, command())

      %{plan: plan, ship: ship}
    end

    test "an inline task goes below a row, above it, or first under it", %{
      conn: conn,
      project: project,
      plan: plan,
      ship: ship
    } do
      below = command()
      above = command()
      child = command()
      path = ~p"/next/projects/#{project.id}/tasks"

      post(conn, path, %{task_id: below, title: "Below", parent_id: nil, after_id: plan.id})
      post(conn, path, %{task_id: above, title: "Above", before_id: plan.id})

      conn =
        post(conn, path, %{task_id: child, title: "Child", parent_id: ship.id})

      assert [
               %{"id" => ^above, "parent_id" => nil},
               %{"title" => "Plan"},
               %{"id" => ^below},
               %{"title" => "Ship"},
               %{"id" => ^child, "parent_id" => parent}
             ] = json_response(conn, 200)["tasks"]

      assert parent == ship.id
    end

    test "drops, reopens, and flags, each answering with fresh props", %{
      conn: conn,
      project: project,
      plan: plan
    } do
      path = "/next/projects/#{project.id}/tasks/#{plan.id}"

      conn = post(conn, "#{path}/state", %{state: "dropped"})

      assert %{"counts" => %{"dropped" => 1}, "project" => %{"id" => _}} =
               json_response(conn, 200)

      conn = post(recycle(conn), "#{path}/state", %{state: "to_do"})
      assert %{"counts" => %{"to_do" => 2}} = json_response(conn, 200)

      conn = post(recycle(conn), "#{path}/flag", %{flagged: true})
      assert [%{"own_flag" => true, "flagged" => true}, _] = json_response(conn, 200)["tasks"]

      conn = post(recycle(conn), "#{path}/state", %{state: "maybe"})
      assert %{"errors" => %{"state" => _}} = json_response(conn, 422)
    end

    test "another user's task or project is refused", %{conn: conn, project: project} do
      other = user_fixture()
      {:ok, theirs} = Projects.create_project(other, %{"title" => "Theirs"}, command())

      {:ok, task} =
        Tasks.create_task(other, %{"title" => "Secret", "project_id" => theirs.id}, command())

      conn = post(conn, ~p"/next/projects/#{project.id}/tasks/#{task.id}/state", %{state: "done"})
      assert %{"errors" => _} = json_response(conn, 422)

      conn =
        post(recycle(conn), ~p"/next/projects/#{project.id}/tasks/#{task.id}/flag", %{
          flagged: true
        })

      assert %{"errors" => _} = json_response(conn, 422)

      conn =
        post(recycle(conn), ~p"/next/projects/#{project.id}/tasks/#{task.id}/place", %{
          parent_id: nil,
          after_id: nil
        })

      assert %{"errors" => _} = json_response(conn, 422)

      conn =
        post(recycle(conn), ~p"/next/projects/#{theirs.id}/tasks", %{
          task_id: command(),
          title: "Sneak",
          command_id: command()
        })

      assert %{"errors" => %{"message" => _}} = json_response(conn, 422)

      conn = post(recycle(conn), ~p"/next/projects/#{theirs.id}/state", %{state: "done"})
      assert %{"errors" => _} = json_response(conn, 422)

      conn = post(recycle(conn), ~p"/next/projects/#{theirs.id}/reviewed", %{})
      assert %{"errors" => _} = json_response(conn, 422)

      assert Tasks.get_task(other, task.id).state == :to_do
      assert Tasks.get_task(other, task.id).flagged == false
      assert Projects.get_project(other, theirs.id).state == :to_do
    end

    test "a task under another user's parent is refused", %{conn: conn, project: project} do
      other = user_fixture()
      {:ok, theirs} = Tasks.create_task(other, %{"title" => "Secret"}, command())

      conn =
        post(conn, ~p"/next/projects/#{project.id}/tasks", %{
          task_id: command(),
          title: "Sneak",
          parent_id: theirs.id
        })

      assert %{"errors" => _} = json_response(conn, 422)
    end
  end

  describe "project writes" do
    test "done, then reopen, answering with the project, its tasks, and the sidebar", %{
      conn: conn,
      user: user,
      project: project
    } do
      conn = post(conn, ~p"/next/projects/#{project.id}/state", %{state: "done"})
      assert %{"project" => %{"state" => "done"}, "nav" => _} = json_response(conn, 200)
      assert Projects.get_project(user, project.id).state == :done

      conn = post(recycle(conn), ~p"/next/projects/#{project.id}/state", %{state: "to_do"})
      assert %{"project" => %{"state" => "to_do"}} = json_response(conn, 200)
    end

    test "marking it reviewed goes on to the next project due, then back to Review", %{
      conn: conn,
      user: user,
      project: project
    } do
      {:ok, other} = Projects.create_project(user, %{"title" => "Other"}, command())

      for p <- [project, other],
          do:
            {:ok, _} =
              Projects.update_project(user, p.id, %{next_review_on: ~D[2020-01-01]}, command())

      conn = post(conn, ~p"/next/projects/#{project.id}/reviewed", %{})
      assert json_response(conn, 200) == %{"to" => "/next/projects/#{other.id}?review=1"}
      refute Marskal.Review.due?(user, Projects.get_project(user, project.id))

      conn = post(recycle(conn), ~p"/next/projects/#{other.id}/reviewed", %{})
      assert json_response(conn, 200) == %{"to" => "/next/review"}
      assert get_session(conn, "phoenix_flash") == %{"info" => "Every project due is reviewed."}
    end
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
