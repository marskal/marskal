defmodule MarskalWeb.TagPageControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Inertia.Testing
  import Marskal.AccountsFixtures

  alias Marskal.Projects
  alias Marskal.Tags
  alias Marskal.Tasks

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, tag} = Tags.create_tag(user, %{"name" => "Home"}, command())
    %{conn: log_in_user(conn, user), user: user, tag: tag}
  end

  defp child_tag(user, parent, name) do
    {:ok, tag} = Tags.create_tag(user, %{"name" => name, "parent_id" => parent.id}, command())
    tag
  end

  defp tagged_task(user, tag, title, attrs \\ %{}) do
    {:ok, task} = Tasks.create_task(user, Map.put(attrs, "title", title), command())
    {:ok, _} = Tags.tag_task(user, task.id, tag.id, command())
    task
  end

  describe "props" do
    test "the tag, its ancestors, the tags inside, and its outline's tasks with their groups",
         %{conn: conn, user: user, tag: tag} do
      garden = child_tag(user, tag, "Garden")
      shed = child_tag(user, garden, "Shed")
      _empty = child_tag(user, tag, "Kitchen")

      both = tagged_task(user, tag, "Sweep")
      {:ok, _} = Tags.tag_task(user, both.id, shed.id, command())
      _mow = tagged_task(user, garden, "Mow")

      # A project's tag counts for its tasks (ADR 0005).
      {:ok, project} = Projects.create_project(user, %{"title" => "Fence"}, command())
      {:ok, _} = Tags.tag_project(user, project.id, garden.id, command())

      {:ok, _} =
        Tasks.create_task(user, %{"title" => "Paint", "project_id" => project.id}, command())

      conn = get(conn, ~p"/tags/#{tag.id}")

      assert inertia_component(conn) == "Tags/Show"
      props = inertia_props(conn)
      assert props.current == %{nav: "tag", id: tag.id}
      assert props.tag.name == "Home"
      assert props.tag.ancestors == []

      assert [
               %{type: "tag", label: "Garden", depth: 0, children: true},
               %{type: "tag", label: "Shed", depth: 1},
               %{type: "tag", label: "Kitchen", depth: 0}
             ] = props.tag.children

      # Each task once, oldest first; a task shows under every tag it carries.
      assert [
               %{title: "Sweep", groups: [tag_id, shed_id]},
               %{title: "Mow", groups: [garden_id]},
               %{title: "Paint", groups: [paint_group]}
             ] = props.tasks

      assert {tag_id, garden_id, shed_id, paint_group} == {tag.id, garden.id, shed.id, garden.id}

      conn = get(recycle(conn), ~p"/tags/#{shed.id}")
      props = inertia_props(conn)
      assert [%{name: "Home"}, %{name: "Garden"}] = props.tag.ancestors
      assert [%{title: "Sweep", groups: [^shed_id]}] = props.tasks
    end

    test "follow the browser's visibility: done tasks only when shown",
         %{conn: conn, user: user, tag: tag} do
      task = tagged_task(user, tag, "Sweep")
      {:ok, _} = Tasks.complete_task(user, task.id, command())

      assert inertia_props(get(conn, ~p"/tags/#{tag.id}")).tasks == []

      conn =
        conn
        |> put_req_cookie("marskal_visibility", "done")
        |> get(~p"/tags/#{tag.id}")

      assert [%{title: "Sweep", state: :done}] = inertia_props(conn).tasks
    end

    test "a dropped tag inside is hidden unless dropped ones are shown",
         %{conn: conn, user: user, tag: tag} do
      old = child_tag(user, tag, "Old")
      {:ok, _} = Tags.set_tag_state(user, old.id, "dropped", command())

      assert inertia_props(get(conn, ~p"/tags/#{tag.id}")).tag.children == []

      conn =
        conn
        |> put_req_cookie("marskal_visibility", "dropped")
        |> get(~p"/tags/#{tag.id}")

      assert [%{label: "Old", tone: "dropped"}] = inertia_props(conn).tag.children
    end

    test "another user's tag goes home", %{conn: conn} do
      other = user_fixture()
      {:ok, theirs} = Tags.create_tag(other, %{"name" => "Theirs"}, command())

      conn = get(conn, ~p"/tags/#{theirs.id}")
      assert redirected_to(conn) =~ "/"
      assert get(recycle(conn), ~p"/tags/not-a-uuid") |> redirected_to() =~ "/"
    end

    test "a page open on a tag deleted elsewhere goes to the Inertia home view on its live reload",
         %{conn: conn, user: user, tag: tag} do
      {:ok, _} = Tags.delete_tag(user, tag.id, command())

      conn =
        conn
        |> put_req_header("x-inertia", "true")
        |> put_req_header("x-inertia-version", "1")
        |> put_req_header("x-inertia-partial-component", "Tags/Show")
        |> put_req_header("x-inertia-partial-data", "tag,tasks")
        |> get(~p"/tags/#{tag.id}")

      assert redirected_to(conn) == "/open"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) == "That tag was deleted."

      # A visit to a missing tag stays an error.
      conn =
        build_conn()
        |> log_in_user(user)
        |> put_req_header("x-inertia", "true")
        |> put_req_header("x-inertia-version", "1")
        |> get(~p"/tags/#{tag.id}")

      assert redirected_to(conn) == "/open"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "That tag is not available."
    end
  end

  describe "task writes" do
    test "adds a task under the client's id, tagged, in No project; then checks it off",
         %{conn: conn, user: user, tag: tag} do
      id = command()
      tag_id = tag.id

      conn =
        post(conn, ~p"/tags/#{tag.id}/tasks", %{
          task_id: id,
          title: "Sweep",
          command_id: command()
        })

      assert %{"tasks" => [%{"id" => ^id, "groups" => [^tag_id]}], "nav" => _, "tag" => _} =
               json_response(conn, 200)

      task = Tasks.get_task(user, id)
      assert task.inbox == false and task.project_id == nil

      conn = post(recycle(conn), ~p"/tags/#{tag.id}/tasks/#{id}/state", %{state: "done"})
      assert %{"tasks" => []} = json_response(conn, 200)
      assert Tasks.get_task(user, id).state == :done

      conn = post(recycle(conn), ~p"/tags/#{tag.id}/tasks/#{id}/flag", %{flagged: true})
      assert json_response(conn, 200)
      assert Tasks.get_task(user, id).flagged
    end

    test "a blank title comes back as an error", %{conn: conn, tag: tag} do
      conn = post(conn, ~p"/tags/#{tag.id}/tasks", %{title: "", command_id: command()})
      assert %{"errors" => %{"title" => _}} = json_response(conn, 422)
    end

    test "another user's tag or task is refused", %{conn: conn, user: user, tag: tag} do
      other = user_fixture()
      {:ok, theirs} = Tags.create_tag(other, %{"name" => "Theirs"}, command())
      {:ok, secret} = Tasks.create_task(other, %{"title" => "Secret"}, command())

      conn = post(conn, ~p"/tags/#{theirs.id}/tasks", %{title: "Sneak"})
      assert %{"errors" => _} = json_response(conn, 422)
      assert Tasks.list_open(user) == []

      conn = post(recycle(conn), ~p"/tags/#{theirs.id}/state", %{state: "on_hold"})
      assert %{"errors" => _} = json_response(conn, 422)
      assert Tags.get_tag(other, theirs.id).state == :active

      conn = post(recycle(conn), ~p"/tags/#{theirs.id}/tags", %{name: "Inside"})
      assert %{"errors" => _} = json_response(conn, 422)

      conn =
        post(recycle(conn), ~p"/tags/#{tag.id}/tasks/#{secret.id}/state", %{state: "done"})

      assert %{"errors" => _} = json_response(conn, 422)
      assert Tasks.get_task(other, secret.id).state == :to_do
    end
  end

  describe "tag writes" do
    test "on hold, dropped, active, each answering with the tag and the sidebar",
         %{conn: conn, user: user, tag: tag} do
      for state <- ~w(on_hold dropped active) do
        conn = post(conn, ~p"/tags/#{tag.id}/state", %{state: state})
        assert %{"tag" => %{"state" => ^state}, "nav" => _} = json_response(conn, 200)
        assert to_string(Tags.get_tag(user, tag.id).state) == state
      end

      conn = post(conn, ~p"/tags/#{tag.id}/state", %{state: "bogus"})
      assert %{"errors" => _} = json_response(conn, 422)
    end

    test "a new tag inside; a name already there is refused",
         %{conn: conn, tag: tag} do
      conn = post(conn, ~p"/tags/#{tag.id}/tags", %{name: "Garden"})

      assert %{"tag" => %{"children" => [%{"label" => "Garden"}]}, "nav" => _} =
               json_response(conn, 200)

      conn = post(recycle(conn), ~p"/tags/#{tag.id}/tags", %{name: "garden"})

      assert %{"errors" => %{"name" => "A tag with that name is already here."}} =
               json_response(conn, 422)
    end
  end

  describe "the board (ADR 0044)" do
    alias Marskal.Perspectives

    defp board(conn, user, tag) do
      conn = post(conn, ~p"/tags/#{tag.id}/layout", %{layout: "board"})
      json_response(conn, 200)
      perspective = Perspectives.tag_perspective(user, Tags.get_tag(user, tag.id))
      {recycle(conn), perspective}
    end

    defp section(user, perspective, name) do
      {:ok, section} =
        Perspectives.create_section(
          user,
          %{name: name, perspective_id: perspective.id},
          command()
        )

      section
    end

    test "a list has no sections and no Done column; the switch makes the board",
         %{conn: conn, user: user, tag: tag} do
      props = conn |> get(~p"/tags/#{tag.id}") |> inertia_props()
      assert {props.tag.layout, props.sections, props.done} == {"list", [], []}

      conn = post(conn, ~p"/tags/#{tag.id}/layout", %{layout: "board"})
      assert %{"tag" => %{"layout" => "board"}, "sections" => []} = json_response(conn, 200)
      assert %{layout: "board"} = Perspectives.tag_perspective(user, Tags.get_tag(user, tag.id))

      conn = post(recycle(conn), ~p"/tags/#{tag.id}/layout", %{layout: "grid"})
      assert %{"errors" => %{"message" => _}} = json_response(conn, 422)
    end

    test "cards come with their subtasks, sub-tags included, each in its placement's column",
         %{conn: conn, user: user, tag: tag} do
      {conn, perspective} = board(conn, user, tag)
      doing = section(user, perspective, "Doing")
      garden = child_tag(user, tag, "Garden")

      sweep = tagged_task(user, tag, "Sweep")
      mow = tagged_task(user, garden, "Mow")

      {:ok, _edge} =
        Tasks.create_task(user, %{"title" => "Edge", "parent_id" => mow.id}, command())

      {:ok, _} = Perspectives.move_card(user, perspective.id, mow.id, doing.id, nil, command())

      props = conn |> get(~p"/tags/#{tag.id}") |> inertia_props()
      doing_id = doing.id
      mow_id = mow.id
      sweep_id = sweep.id

      assert [
               %{id: ^mow_id, section_id: ^doing_id},
               %{title: "Edge", parent_id: ^mow_id},
               %{id: ^sweep_id, section_id: nil}
             ] = props.tasks

      assert props.sections == [%{id: doing.id, name: "Doing"}]
    end

    test "sections are added, renamed, moved, and removed; a list has none to change",
         %{conn: conn, user: user, tag: tag} do
      conn = post(conn, ~p"/tags/#{tag.id}/sections", %{name: "Now"})
      assert %{"errors" => %{"message" => _}} = json_response(conn, 422)

      {conn, _perspective} = board(recycle(conn), user, tag)
      id = command()

      conn =
        post(conn, ~p"/tags/#{tag.id}/sections", %{
          section_id: id,
          name: "Now",
          command_id: command()
        })

      assert %{"sections" => [%{"id" => ^id, "name" => "Now"}]} = json_response(conn, 200)

      conn = post(recycle(conn), ~p"/tags/#{tag.id}/sections", %{name: "now"})
      assert %{"errors" => %{"message" => "is already used here"}} = json_response(conn, 422)

      conn = post(recycle(conn), ~p"/tags/#{tag.id}/sections", %{name: "Later"})
      conn = post(recycle(conn), ~p"/tags/#{tag.id}/sections/#{id}/name", %{name: "Soon"})

      assert %{"sections" => [%{"name" => "Soon"}, %{"name" => "Later"} = later]} =
               json_response(conn, 200)

      conn =
        post(recycle(conn), ~p"/tags/#{tag.id}/sections/#{id}/place", %{after_id: later["id"]})

      assert %{"sections" => [%{"name" => "Later"}, %{"id" => ^id}]} = json_response(conn, 200)

      conn = delete(recycle(conn), ~p"/tags/#{tag.id}/sections/#{id}")
      assert %{"sections" => [%{"name" => "Later"}]} = json_response(conn, 200)
    end

    test "a card moves between columns; a Done one dropped on a column reopens there",
         %{conn: conn, user: user, tag: tag} do
      {conn, perspective} = board(conn, user, tag)
      doing = section(user, perspective, "Doing")
      [a, b] = for title <- ~w(A B), do: tagged_task(user, tag, title)

      conn =
        post(conn, ~p"/tags/#{tag.id}/tasks/#{b.id}/place", %{after_id: nil, section_id: doing.id})

      doing_id = doing.id
      b_id = b.id

      assert %{"tasks" => [%{"id" => ^b_id, "section_id" => ^doing_id}, _]} =
               json_response(conn, 200)

      # After A, an unplaced card: A is filed first, so B lands right after it.
      conn =
        post(recycle(conn), ~p"/tags/#{tag.id}/tasks/#{b.id}/place", %{
          after_id: a.id,
          section_id: nil
        })

      assert [a.id, b.id] == Enum.map(json_response(conn, 200)["tasks"], & &1["id"])
      assert map_size(Perspectives.placements(perspective)) == 2

      {:ok, _} = Tasks.complete_task(user, a.id, command())

      conn =
        post(recycle(conn), ~p"/tags/#{tag.id}/tasks/#{a.id}/place", %{
          after_id: nil,
          section_id: doing.id,
          state: "to_do"
        })

      json_response(conn, 200)
      assert Tasks.get_task(user, a.id).state == :to_do
      assert Perspectives.placements(perspective)[a.id].section_id == doing.id

      conn = post(recycle(conn), ~p"/tags/#{tag.id}/tasks/#{a.id}/place", %{section_id: "nope"})
      assert %{"errors" => %{"message" => _}} = json_response(conn, 422)
    end

    test "a new card goes where it was added", %{conn: conn, user: user, tag: tag} do
      {conn, perspective} = board(conn, user, tag)
      doing = section(user, perspective, "Doing")
      first = tagged_task(user, tag, "First")

      add = fn conn, attrs ->
        id = command()
        params = Map.merge(%{task_id: id, title: "New", command_id: command()}, attrs)
        conn = post(conn, ~p"/tags/#{tag.id}/tasks", params)
        json_response(conn, 200)
        {recycle(conn), id}
      end

      {conn, backlog} = add.(conn, %{section_id: nil})
      {conn, in_section} = add.(conn, %{section_id: doing.id})
      {_conn, before} = add.(conn, %{before_id: first.id, section_id: nil})

      placements = Perspectives.placements(perspective)
      refute Map.has_key?(placements, backlog)
      assert placements[in_section].section_id == doing.id
      assert placements[before].section_id == nil
      refute Map.has_key?(placements, first.id)

      assert Enum.all?([backlog, in_section, before], &Tasks.get_task(user, &1))
    end

    test "the Done column holds the last 7 days' Done cards", %{conn: conn, user: user, tag: tag} do
      {conn, _perspective} = board(conn, user, tag)
      done = tagged_task(user, tag, "Done")
      {:ok, _} = Tasks.complete_task(user, done.id, command())
      _open = tagged_task(user, tag, "Open")

      props = conn |> get(~p"/tags/#{tag.id}") |> inertia_props()
      assert [%{title: "Done"}] = props.done
      assert [%{title: "Open"}] = props.tasks
    end
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
