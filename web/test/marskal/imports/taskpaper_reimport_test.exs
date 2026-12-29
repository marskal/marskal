defmodule Marskal.Imports.TaskpaperReimportTest do
  use Marskal.DataCase, async: true

  alias Marskal.AccountsFixtures
  alias Marskal.ImportBatch
  alias Marskal.Imports.Applier
  alias Marskal.Imports.Parser
  alias Marskal.Projects
  alias Marskal.Projects.Project
  alias Marskal.Sections
  alias Marskal.Tasks
  alias Marskal.Tasks.Task

  setup do
    %{user: AccountsFixtures.user_fixture()}
  end

  test "a line added after a task the user filed in a section comes in", %{user: user} do
    {:ok, _} = apply!(user, "Move house:\n\t- Pack\n")
    project = Repo.get_by!(Project, user_id: user.id, title: "Move house")
    pack = Repo.get_by!(Task, user_id: user.id, title: "Pack")
    doing = section!(user, project, "Doing")
    {:ok, _} = Tasks.patch_task(user, pack.id, %{"section_id" => doing.id}, uuid())

    # "Pack" is no longer a sibling of a new task in the backlog, so the
    # new task cannot be placed after it.
    assert {:ok, _} = apply!(user, "Move house:\n\t- Pack\n\t- Clean\n")

    clean = Repo.get_by!(Task, user_id: user.id, title: "Clean")
    assert clean.project_id == project.id
    assert clean.section_id == nil
    assert Repo.get!(Task, pack.id).section_id == doing.id
  end

  test "a line added after a task the user indented comes in", %{user: user} do
    {:ok, _} = apply!(user, "Move house:\n\t- Kitchen\n\t- Pack\n")
    kitchen = Repo.get_by!(Task, user_id: user.id, title: "Kitchen")
    pack = Repo.get_by!(Task, user_id: user.id, title: "Pack")
    {:ok, _} = Tasks.patch_task(user, pack.id, %{"parent_id" => kitchen.id}, uuid())

    assert {:ok, _} = apply!(user, "Move house:\n\t- Kitchen\n\t- Pack\n\t- Clean\n")

    clean = Repo.get_by!(Task, user_id: user.id, title: "Clean")
    assert clean.parent_id == nil
    assert clean.project_id == kitchen.project_id
    assert clean.rank > Repo.get!(Task, kitchen.id).rank
    assert Repo.get!(Task, pack.id).parent_id == kitchen.id
  end

  test "an @id link keeps the board and the section, which an outline cannot say",
       %{user: user} do
    {:ok, project} =
      Projects.create_project(user, %{"title" => "Move house", "layout" => "board"}, uuid())

    doing = section!(user, project, "Doing")

    {:ok, pack} =
      Tasks.create_task(
        user,
        %{
          "title" => "Pack",
          "inbox" => false,
          "project_id" => project.id,
          "section_id" => doing.id
        },
        uuid()
      )

    outline = "Move house: @id(#{project.id})\n\t- Pack @id(#{pack.id})\n"
    assert {:ok, _} = apply!(user, outline)

    # Compared together, so a failure shows both.
    assert %{
             layout: Repo.get!(Project, project.id).layout,
             section_id: Repo.get!(Task, pack.id).section_id
           } == %{layout: :board, section_id: doing.id}
  end

  test "an @id line moved to another project leaves its section", %{user: user} do
    {:ok, project} = Projects.create_project(user, %{"title" => "Move house"}, uuid())
    doing = section!(user, project, "Doing")

    {:ok, pack} =
      Tasks.create_task(
        user,
        %{
          "title" => "Pack",
          "inbox" => false,
          "project_id" => project.id,
          "section_id" => doing.id
        },
        uuid()
      )

    assert {:ok, _} = apply!(user, "Holiday:\n\t- Pack @id(#{pack.id})\n")

    holiday = Repo.get_by!(Project, user_id: user.id, title: "Holiday")
    moved = Repo.get!(Task, pack.id)
    assert moved.project_id == holiday.id
    assert moved.section_id == nil
  end

  test "an @id of a task with subtasks links the task", %{user: user} do
    {:ok, trip} = Tasks.create_task(user, %{"title" => "Trip", "inbox" => false}, uuid())

    {:ok, pack} =
      Tasks.create_task(
        user,
        %{"title" => "Pack", "inbox" => false, "parent_id" => trip.id},
        uuid()
      )

    outline = "- Trip @id(#{trip.id})\n\t- Pack @id(#{pack.id})\n\t- Drive\n"
    assert {:ok, batch} = apply!(user, outline)

    assert Repo.all_by(Project, user_id: user.id) == []
    assert Repo.get!(Task, pack.id).parent_id == trip.id
    assert Repo.get_by!(Task, user_id: user.id, title: "Drive").parent_id == trip.id
    assert Repo.aggregate(Task, :count) == 3
    assert batch.stats["updated"]["tasks"] == 0
  end

  test "a line that comes to be written as another kind keeps its record", %{user: user} do
    {:ok, _} = apply!(user, "- Trip\nArea:\n\tOne:\n- Work\n\t- Call\n")

    assert {:ok, batch} =
             apply!(user, "- Trip\n\t- Pack\nArea:\n\t- Loose\n\tOne:\n- Work\n")

    trip = Repo.get_by!(Task, user_id: user.id, title: "Trip")
    assert Repo.get_by!(Task, user_id: user.id, title: "Pack").parent_id == trip.id
    assert Repo.get_by!(Task, user_id: user.id, title: "Loose").inbox
    assert titles(user) == ~w(One Work)
    assert batch.stats["recreated"] == 0
  end

  test "a deleted record comes back as the kind the file writes", %{user: user} do
    {:ok, _} = apply!(user, "- Trip\n")
    trip = Repo.get_by!(Task, user_id: user.id, title: "Trip")
    {:ok, _} = Tasks.delete_task(user, trip.id, uuid())

    outline = "- Trip\n\t- Pack\n"
    assert {:ok, %{stats: %{"recreated" => 1}}} = apply!(user, outline)
    assert titles(user) == ["Trip"]
    assert {:ok, %{stats: %{"recreated" => 0}}} = apply!(user, outline)
    assert titles(user) == ["Trip"]
  end

  test "a project and a task with one @id both come in", %{user: user} do
    assert {:ok, _} = apply!(user, "Work: @id(1)\n\t- Call @id(1)\n\t- Mail\n")
    project = Repo.get_by!(Project, user_id: user.id, title: "Work")

    for title <- ~w(Call Mail),
        do: assert(Repo.get_by!(Task, user_id: user.id, title: title).project_id == project.id)
  end

  test "a value that cannot be read leaves the one from before", %{user: user} do
    fields = %{
      "due_at" => ~U[2026-10-21 10:00:00Z],
      "defer_until" => ~U[2026-10-20 10:00:00Z],
      "planned_at" => ~U[2026-10-20 12:00:00Z],
      "url" => "https://example.com/x"
    }

    {:ok, task} =
      Tasks.create_task(user, Map.merge(fields, %{"title" => "Pack", "inbox" => false}), uuid())

    {:ok, project} = Projects.create_project(user, Map.put(fields, "title", "Work"), uuid())
    bad = "@due(next friday) @defer(soon) @planned(later) @url(nope)"
    outline = "- Pack @id(#{task.id}) #{bad}\nWork: @id(#{project.id}) #{bad}\n"
    kept = [:due_at, :defer_until, :planned_at, :url]

    for _ <- 1..2 do
      assert {:ok, _} = apply!(user, outline)
      assert Map.take(Repo.get!(Task, task.id), kept) == Map.take(task, kept)
      assert Map.take(Repo.get!(Project, project.id), kept) == Map.take(project, kept)
    end

    # Leaving the tag out still clears the date.
    assert {:ok, _} = apply!(user, "- Pack @id(#{task.id})\n")
    assert Repo.get!(Task, task.id).due_at == nil
  end

  test "renaming a line with an @id keeps the lines under it", %{user: user} do
    {:ok, _} = apply!(user, "Move: @id(p1)\n\t- Pack\n\t\t- Boxes\n")
    assert {:ok, _} = apply!(user, "Move house: @id(p1)\n\t- Pack\n\t\t- Boxes\n")

    assert titles(user) == ["Move house"]
    assert Repo.aggregate(Task, :count) == 2
  end

  test "a line that gets an @id later keeps the lines under it", %{user: user} do
    {:ok, _} = apply!(user, "Move:\n\t- Pack\n\t\t- Boxes\n")
    [move] = Repo.all_by(Project, user_id: user.id)
    outline = "Move: @id(#{move.id})\n\t- Pack\n\t\t- Boxes\n"

    for _ <- 1..2, do: assert({:ok, _} = apply!(user, outline))
    assert titles(user) == ["Move"]
    assert Repo.aggregate(Task, :count) == 2
  end

  test "a nested project is filed after the one it was in", %{user: user} do
    assert {:ok, _} = apply!(user, "A:\nB:\nC:\n\t- task\n\tInner:\n")
    assert titles(user) == ~w(A B C Inner)
  end

  defp titles(user) do
    [user_id: user.id]
    |> then(&Repo.all_by(Project, &1))
    |> Enum.sort_by(& &1.rank)
    |> Enum.map(& &1.title)
  end

  defp apply!(user, outline) do
    {:ok, batch} =
      %ImportBatch{}
      |> ImportBatch.changeset(%{
        user_id: user.id,
        source: "taskpaper",
        channel: :file,
        status: :pending,
        filename: "outline.taskpaper",
        payload: outline
      })
      |> Repo.insert()

    batch |> Parser.call() |> Applier.call()
  end

  defp section!(user, project, name) do
    {:ok, section} =
      Sections.create_section(user, %{"name" => name, "project_id" => project.id}, uuid())

    section
  end

  defp uuid, do: Ecto.UUID.generate(version: 7)
end
