defmodule Marskal.SectionsTest do
  use Marskal.DataCase, async: true

  alias Marskal.AccountsFixtures
  alias Marskal.Changes.Change
  alias Marskal.Projects
  alias Marskal.Projects.Project
  alias Marskal.Recurrence
  alias Marskal.Repo
  alias Marskal.Sections
  alias Marskal.Sections.Section
  alias Marskal.Sync
  alias Marskal.Sync.Push
  alias Marskal.Tasks
  alias Marskal.Tasks.Task

  setup do
    user = AccountsFixtures.user_fixture()
    {:ok, project} = Projects.create_project(user, %{title: "Move house"}, uuid())
    %{user: user, project: project}
  end

  describe "sections" do
    test "go last, in order, trimmed and in NFC", %{user: user, project: project} do
      pack = section(user, project, "  Pack ")
      move = section(user, project, "Café")

      assert [^pack, ^move] = Sections.list_sections(user, project.id)
      assert pack.name == "Pack"
      assert move.name == "Café"
      assert pack.rank < move.rank
    end

    test "the web form refuses a name already used, sync does not",
         %{user: user, project: project} do
      section(user, project, "Doing")

      assert {:error, changeset} =
               Sections.create_section(user, attrs(project, "doing"), uuid(), unique_name: true)

      assert "is already used here" in errors_on(changeset).name
      assert {:ok, _} = Sections.create_section(user, attrs(project, "Doing"), uuid())
    end

    test "a project holds at most 50", %{user: user, project: project} do
      for n <- 1..50, do: section(user, project, "S#{n}")

      assert {:error, :too_many_sections} =
               Sections.create_section(user, attrs(project, "One more"), uuid())
    end

    test "only in the user's own live project", %{user: user, project: project} do
      other = AccountsFixtures.user_fixture()

      assert {:error, changeset} = Sections.create_section(other, attrs(project, "Mine"), uuid())
      assert "must belong to you" in errors_on(changeset).project_id

      {:ok, _} = Projects.delete_project(user, project.id, uuid())
      assert {:error, _} = Sections.create_section(user, attrs(project, "Late"), uuid())
    end

    test "move among the project's sections", %{user: user, project: project} do
      [a, b, c] = for name <- ~w(A B C), do: section(user, project, name)

      {:ok, _} = Sections.move_section(user, c.id, nil, uuid())
      {:ok, _} = Sections.move_section(user, a.id, b.id, uuid())

      assert names(Sections.list_sections(user, project.id)) == ~w(C B A)
      assert {:error, :not_a_sibling} = Sections.move_section(user, a.id, uuid(), uuid())
    end
  end

  describe "the database" do
    test "refuses a section from another project", %{user: user, project: project} do
      {:ok, other} = Projects.create_project(user, %{title: "Other"}, uuid())
      elsewhere = section(user, other, "Elsewhere")
      task = task(user, project, "Box")

      assert_raise Postgrex.Error, ~r/tasks_section_id_fkey/, fn ->
        Repo.query!("UPDATE tasks SET section_id = $1 WHERE id = $2", [
          Ecto.UUID.dump!(elsewhere.id),
          Ecto.UUID.dump!(task.id)
        ])
      end
    end

    test "refuses a filed subtask and a filed inbox task", %{user: user, project: project} do
      pack = section(user, project, "Pack")
      parent = task(user, project, "Kitchen")
      {:ok, child} = Tasks.create_task(user, %{title: "Plates", parent_id: parent.id}, uuid())
      {:ok, inbox} = Tasks.create_task(user, %{title: "Call"}, uuid())

      for task <- [child, inbox] do
        assert_raise Postgrex.Error, ~r/tasks_section_root|tasks_section_id_fkey/, fn ->
          Repo.query!("UPDATE tasks SET section_id = $1 WHERE id = $2", [
            Ecto.UUID.dump!(pack.id),
            Ecto.UUID.dump!(task.id)
          ])
        end
      end
    end
  end

  describe "filing tasks" do
    test "a new task goes last in its section", %{user: user, project: project} do
      pack = section(user, project, "Pack")
      backlog = task(user, project, "Backlog")
      a = task(user, project, "A", pack)
      b = task(user, project, "B", pack)

      assert a.section_id == pack.id
      assert a.rank < b.rank
      # The section is its own sibling group, so its first task starts
      # from the first rank, not after the backlog's.
      assert a.rank == backlog.rank
    end

    test "a subtask or an inbox task is never filed", %{user: user, project: project} do
      pack = section(user, project, "Pack")
      parent = task(user, project, "Kitchen", pack)

      {:ok, child} =
        Tasks.create_task(
          user,
          %{title: "Plates", parent_id: parent.id, section_id: pack.id},
          uuid()
        )

      assert child.section_id == nil
    end

    test "a discarded section takes no tasks", %{user: user, project: project} do
      pack = section(user, project, "Pack")
      {:ok, _} = Sections.delete_section(user, pack.id, uuid())

      assert {:error, changeset} =
               Tasks.create_task(
                 user,
                 %{title: "Box", project_id: project.id, section_id: pack.id},
                 uuid()
               )

      assert "must be a section of the task's project" in errors_on(changeset).section_id
    end

    test "a project without sections keeps its order", %{user: user, project: project} do
      [_a, _b, c] = for title <- ~w(A B C), do: task(user, project, title)
      {:ok, _} = Tasks.move_task_up(user, c.id, uuid())

      assert titles(Tasks.list_project_tasks(user, project.id)) == ~w(A C B)
    end

    test "moving up and down stays in the section", %{user: user, project: project} do
      pack = section(user, project, "Pack")
      _backlog = task(user, project, "Backlog")
      first = task(user, project, "First", pack)
      second = task(user, project, "Second", pack)

      {:ok, moved} = Tasks.move_task_up(user, second.id, uuid())
      assert moved.section_id == pack.id
      assert {:error, :first} = Tasks.move_task_up(user, moved.id, uuid())

      {:ok, _} = Tasks.move_task_up(user, first.id, uuid())
      assert {:error, :last} = Tasks.move_task_down(user, second.id, uuid())
    end
  end

  describe "clearing the section" do
    setup %{user: user, project: project} do
      pack = section(user, project, "Pack")

      %{
        pack: pack,
        above: task(user, project, "Above", pack),
        task: task(user, project, "Box", pack)
      }
    end

    test "indent clears it, outdent takes the parent's", %{user: user, task: task, pack: pack} do
      {:ok, indented} = Tasks.indent_task(user, task.id, uuid())
      assert indented.section_id == nil
      assert indented.parent_id

      {:ok, outdented} = Tasks.outdent_task(user, task.id, uuid())
      assert outdented.section_id == pack.id
      assert outdented.parent_id == nil
    end

    test "a move to another location clears it", %{user: user, task: task} do
      {:ok, other} = Projects.create_project(user, %{title: "Other"}, uuid())

      {:ok, moved} = Tasks.move_task(user, task.id, other.id, uuid())
      assert moved.section_id == nil

      {:ok, moved} = Tasks.move_task(user, task.id, :inbox, uuid())
      assert moved.section_id == nil
    end

    test "an old client's patch without section_id clears it", %{user: user, task: task} do
      {:ok, other} = Projects.create_project(user, %{title: "Other"}, uuid())

      assert [%{status: "applied"}] =
               Push.push(user, [patch("task", task.id, %{"project_id" => other.id})])

      assert %Task{section_id: nil, project_id: project_id} = Tasks.get_task(user, task.id)
      assert project_id == other.id
    end

    test "a patch of parent_id clears it, whatever it sends",
         %{user: user, task: task, above: above, pack: pack} do
      fields = %{"parent_id" => above.id, "section_id" => pack.id}
      assert [%{status: "applied"}] = Push.push(user, [patch("task", task.id, fields)])
      assert %Task{section_id: nil} = Tasks.get_task(user, task.id)
    end

    test "a rank patch keeps it", %{user: user, task: task, pack: pack} do
      fields = %{"rank" => "a"}
      assert [%{status: "applied"}] = Push.push(user, [patch("task", task.id, fields)])
      assert %Task{section_id: section_id, rank: "a"} = Tasks.get_task(user, task.id)
      assert section_id == pack.id
    end
  end

  describe "moving cards" do
    test "between sections is one patch of section_id and rank",
         %{user: user, project: project} do
      pack = section(user, project, "Pack")
      unpack = section(user, project, "Unpack")
      task = task(user, project, "Box", pack)

      command = patch("task", task.id, %{"section_id" => unpack.id, "rank" => "V"})
      assert [%{status: "applied"}] = Push.push(user, [command])

      assert %Change{patch: patch} = Repo.get_by(Change, command_id: command["id"])
      assert patch == %{"section_id" => unpack.id}

      assert [%{status: "applied"}] =
               Push.push(user, [patch("task", task.id, %{"section_id" => nil})])

      assert %Task{section_id: nil} = Tasks.get_task(user, task.id)
    end

    test "a section of another project or a discarded one is invalid",
         %{user: user, project: project} do
      {:ok, other} = Projects.create_project(user, %{title: "Other"}, uuid())
      elsewhere = section(user, other, "Elsewhere")
      gone = section(user, project, "Gone")
      {:ok, _} = Sections.delete_section(user, gone.id, uuid())
      task = task(user, project, "Box")

      for section <- [elsewhere, gone] do
        assert [%{status: "rejected", reason: "invalid"}] =
                 Push.push(user, [patch("task", task.id, %{"section_id" => section.id})])
      end

      assert [%{status: "rejected", reason: "invalid"}] =
               Push.push(user, [patch("task", task.id, %{"section_id" => "nope"})])
    end

    test "completing keeps the section, reopening returns to it",
         %{user: user, project: project} do
      pack = section(user, project, "Pack")
      task = task(user, project, "Box", pack)

      {:ok, done} = Tasks.complete_task(user, task.id, uuid())
      assert done.section_id == pack.id

      {:ok, reopened} = Tasks.reopen_task(user, task.id, uuid())
      assert reopened.section_id == pack.id
    end

    test "a Done card dropped on a column is one command", %{user: user, project: project} do
      pack = section(user, project, "Pack")
      unpack = section(user, project, "Unpack")
      task = task(user, project, "Box", pack)
      {:ok, _} = Tasks.complete_task(user, task.id, uuid())

      fields = %{"state" => "to_do", "section_id" => unpack.id, "rank" => "V"}
      command = patch("task", task.id, fields)
      assert [%{status: "applied"}] = Push.push(user, [command])

      assert [_] = Repo.all(from c in Change, where: c.command_id == ^command["id"])
      assert %Task{state: :to_do, section_id: section_id} = Tasks.get_task(user, task.id)
      assert section_id == unpack.id
    end
  end

  describe "removing a section" do
    test "its To-Do roots go to the end of the backlog in order, resolved ones leave it",
         %{user: user, project: project} do
      pack = section(user, project, "Pack")
      backlog = task(user, project, "Backlog")
      a = task(user, project, "A", pack)
      done = task(user, project, "Done", pack)
      b = task(user, project, "B", pack)
      {:ok, _} = Tasks.complete_task(user, done.id, uuid())

      {:ok, removed} = Sections.delete_section(user, pack.id, uuid())

      assert removed.discarded_at
      assert Sections.list_sections(user, project.id) == []
      assert_backlog(project, [backlog, a, b], done)
    end

    test "from a push that discards the section", %{user: user, project: project} do
      pack = section(user, project, "Pack")
      backlog = task(user, project, "Backlog")
      a = task(user, project, "A", pack)
      done = task(user, project, "Done", pack)
      b = task(user, project, "B", pack)
      {:ok, _} = Tasks.drop_task(user, done.id, uuid())

      discard =
        patch("section", pack.id, %{"discarded_at" => DateTime.to_iso8601(DateTime.utc_now())})

      assert [%{status: "applied"}] = Push.push(user, [discard])
      assert_backlog(project, [backlog, a, b], done)
    end
  end

  describe "recurrence" do
    test "a repeating task stays in its section, right after the latest",
         %{user: user, project: project} do
      pack = section(user, project, "Pack")
      due = DateTime.add(DateTime.utc_now(:second), -1, :hour)

      {:ok, task} =
        Tasks.create_task(
          user,
          %{title: "Water plants", project_id: project.id, section_id: pack.id, due_at: due},
          uuid()
        )

      after_it = task(user, project, "Later", pack)
      rule = %{mode: :on_completion, anchor: :due, interval: 1, frequency: :days}
      {:ok, _} = Recurrence.repeat_task(user, task.id, rule, uuid())
      {:ok, _} = Tasks.complete_task(user, task.id, uuid())

      [next] = to_do_in(user, project, pack) -- [after_it.id]
      next = Tasks.get_task(user, next)
      assert next.title == "Water plants"
      assert next.rank > task.rank and next.rank < after_it.rank
    end

    test "a repeating task whose section is gone lands in the backlog",
         %{user: user, project: project} do
      pack = section(user, project, "Pack")
      due = DateTime.add(DateTime.utc_now(:second), -1, :hour)

      {:ok, task} =
        Tasks.create_task(
          user,
          %{title: "Water plants", project_id: project.id, section_id: pack.id, due_at: due},
          uuid()
        )

      rule = %{mode: :on_completion, anchor: :due, interval: 1, frequency: :days}
      {:ok, _} = Recurrence.repeat_task(user, task.id, rule, uuid())
      # The sync race ADR 0041 allows for: a section discarded with a task
      # still in it.
      Repo.update!(Ecto.Changeset.change(pack, discarded_at: DateTime.utc_now(:second)))
      {:ok, _} = Tasks.complete_task(user, task.id, uuid())

      assert [%Task{title: "Water plants", section_id: nil}] =
               Tasks.list_project_tasks(user, project.id)
    end

    test "a repeating project copies its layout, sections, and filing",
         %{user: user, project: project} do
      due = DateTime.add(DateTime.utc_now(:second), -1, :hour)

      {:ok, project} =
        Projects.update_project(user, project.id, %{layout: :board, due_at: due}, uuid())

      pack = section(user, project, "Pack")
      unpack = section(user, project, "Unpack")
      gone = section(user, project, "Gone")
      {:ok, _} = Sections.delete_section(user, gone.id, uuid())
      box = task(user, project, "Box", unpack)
      _loose = task(user, project, "Loose")

      rule = %{mode: :on_completion, anchor: :due, interval: 7, frequency: :days}
      {:ok, series} = Recurrence.repeat_project(user, project.id, rule, uuid())
      {:ok, _} = Projects.complete_project(user, project.id, uuid())

      next =
        Repo.one!(from p in Project, where: p.series_id == ^series.id and p.id != ^project.id)

      assert next.layout == :board
      sections = Sections.list_sections(user, next.id)
      assert names(sections) == ~w(Pack Unpack)

      assert ids(sections) == [
               Marskal.Uuid.v5(next.id, pack.id),
               Marskal.Uuid.v5(next.id, unpack.id)
             ]

      copies = Tasks.list_project_tasks(user, next.id)
      copied_box = Enum.find(copies, &(&1.id == Marskal.Uuid.v5(next.id, box.id)))
      assert copied_box.section_id == Marskal.Uuid.v5(next.id, unpack.id)
      assert %Task{section_id: nil} = Enum.find(copies, &(&1.title == "Loose"))
    end
  end

  describe "sync" do
    test "pull carries sections, task sections, and the layout", %{user: user, project: project} do
      pack = section(user, project, "Pack")
      task = task(user, project, "Box", pack)

      %{rows: rows} = Sync.pull(user, nil)

      assert [%{"id" => id, "project_id" => project_id, "name" => "Pack", "rank" => _}] =
               rows["section"]

      assert id == pack.id
      assert project_id == project.id
      assert [%{"section_id" => section_id}] = rows["task"]
      assert section_id == pack.id and hd(rows["task"])["id"] == task.id
      assert [%{"layout" => "list"}] = rows["project"]
    end

    test "push inserts, renames, and reorders a section", %{user: user, project: project} do
      id = uuid()

      assert [%{status: "applied"}, %{status: "applied"}] =
               Push.push(user, [
                 insert("section", id, %{
                   "name" => "Pack",
                   "project_id" => project.id,
                   "rank" => "V"
                 }),
                 patch("section", id, %{"name" => "Packing", "rank" => "W"})
               ])

      assert %Section{name: "Packing", rank: "W"} = Sections.get_section(user, id)

      assert [%{status: "rejected", reason: "field_not_allowed"}] =
               Push.push(user, [patch("section", id, %{"project_id" => uuid()})])
    end

    test "push sets the layout", %{user: user, project: project} do
      assert [%{status: "applied"}] =
               Push.push(user, [patch("project", project.id, %{"layout" => "board"})])

      assert %Project{layout: :board} = Projects.get_project(user, project.id)

      assert [%{status: "rejected", reason: "invalid"}] =
               Push.push(user, [patch("project", project.id, %{"layout" => "grid"})])
    end

    test "entities apply in the order the replica uses" do
      assert Sync.entity_types() ==
               ~w(user_preferences recurrence_series project_folder project
               section perspective perspective_section tag task task_tag project_tag perspective_placement)
    end
  end

  defp assert_backlog(project, to_do, resolved) do
    in_order =
      Task
      |> where([t], t.project_id == ^project.id and is_nil(t.section_id))
      |> where([t], t.state == :to_do)
      |> order_by([t], asc: t.rank, asc: t.id)
      |> Repo.all()

    assert ids(in_order) == ids(to_do)
    assert %Task{section_id: nil} = Repo.get!(Task, resolved.id)
  end

  defp to_do_in(user, project, section) do
    user
    |> Tasks.list_project_tasks(project.id)
    |> Enum.filter(&(&1.section_id == section.id))
    |> ids()
  end

  defp section(user, project, name) do
    {:ok, section} = Sections.create_section(user, attrs(project, name), uuid())
    section
  end

  defp attrs(project, name), do: %{name: name, project_id: project.id}

  defp task(user, project, title, section \\ nil) do
    {:ok, task} =
      Tasks.create_task(
        user,
        %{title: title, project_id: project.id, section_id: section && section.id},
        uuid()
      )

    task
  end

  defp insert(entity, id, fields),
    do: %{
      "id" => uuid(),
      "entity" => entity,
      "entity_id" => id,
      "op" => "insert",
      "fields" => fields
    }

  defp patch(entity, id, fields),
    do: %{
      "id" => uuid(),
      "entity" => entity,
      "entity_id" => id,
      "op" => "patch",
      "fields" => fields
    }

  defp ids(records), do: Enum.map(records, & &1.id)
  defp names(sections), do: Enum.map(sections, & &1.name)
  defp titles(tasks), do: Enum.map(tasks, & &1.title)
  defp uuid, do: Ecto.UUID.generate(version: 7)
end
