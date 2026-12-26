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
