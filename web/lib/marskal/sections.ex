defmodule Marskal.Sections do
  @moduledoc """
  A project's sections and the commands that change them (ADR 0041).

  A section is a named stage among a project's root tasks. Only the
  project page reads sections; the task holds its place in `section_id`.
  """

  import Ecto.Query
  alias Marskal.Accounts.User
  alias Marskal.Changes
  alias Marskal.Projects
  alias Marskal.Projects.Project
  alias Marskal.Rank
  alias Marskal.Repo
  alias Marskal.Sections.Section
  alias Marskal.Tasks.Outline
  alias Marskal.Tasks.Task

  @max_per_project 50

  @doc "The most live sections one project may have."
  def max_per_project, do: @max_per_project

  @doc "A project's live sections, in order."
  def list_sections(%User{} = user, project_id) do
    user
    |> live_sections(project_id)
    |> order_by([s], asc: s.rank, asc: s.id)
    |> Repo.all()
  end

  @doc "A live section the user owns."
  def get_section(%User{} = user, id) do
    case Repo.get_owned(Section, user, id) do
      %Section{discarded_at: nil} = section -> section
      _ -> nil
    end
  end

  @doc """
  A new section in a live project, last unless it is given a rank. A
  project holds at most `max_per_project/0` live sections. With
  `unique_name: true` a name already used in the project is refused, as
  the web form does; sync allows it (ADR 0041).
  """
  def create_section(%User{} = user, attrs, command_id, opts \\ []) when is_map(attrs) do
    Changes.apply(user, command_id, "section", fn ->
      changeset = Section.create_changeset(%Section{}, user, attrs)

      with {:ok, project} <- live_project(user, changeset),
           :ok <- room_for_one(user, project) do
        changeset
        |> put_new_rank(user, project.id)
        |> unique_name(user, project.id, opts)
        |> insert()
      end
    end)
  end

  defp insert(changeset) do
    case Repo.insert(changeset) do
      {:ok, section} -> {:ok, section, changeset}
      {:error, changeset} -> {:error, changeset}
    end
  end

  @doc "Patch the name, the rank, or both. `unique_name:` is as for `create_section/4`."
  def update_section(%User{} = user, id, attrs, command_id, opts \\ []) when is_map(attrs) do
    Changes.apply(user, command_id, "section", fn ->
      case get_section(user, id) do
        nil ->
          {:error, :not_found}

        section ->
          section
          |> Section.update_changeset(attrs)
          |> unique_name(user, section.project_id, opts)
          |> Changes.commit()
      end
    end)
  end

  def rename_section(user, id, name, command_id, opts \\ []),
    do: update_section(user, id, %{name: name}, command_id, opts)

  @doc """
  Moves the section right after `after_id`, another section of its
  project, or first for `nil`.
  """
  def move_section(%User{} = user, id, after_id, command_id) do
    Changes.apply(user, command_id, "section", fn ->
      with %Section{} = section <- get_section(user, id) || {:error, :not_found},
           {:ok, rank} <- rank_after(user, section, after_id) do
        section |> Section.update_changeset(%{rank: rank}) |> Changes.commit()
      end
    end)
  end

  @doc """
  Discards the section. Its To-Do root tasks go to the end of the
  backlog, in their order, and its Done and Dropped tasks leave it too.
  No task is discarded. Each task gets its own change under a command id
  derived from this one.
  """
  def delete_section(%User{} = user, id, command_id) do
    Changes.apply(user, command_id, "section", fn ->
      case get_section(user, id) do
        nil -> {:error, :not_found}
        section -> discard_section(user, command_id, section)
      end
    end)
  end

  defp discard_section(user, command_id, section) do
    tasks =
      Task
      |> where([t], t.section_id == ^section.id and is_nil(t.discarded_at))
      |> order_by([t], asc: t.rank, asc: t.id)
      |> Repo.all()

    {to_do, resolved} = Enum.split_with(tasks, &(&1.state == :to_do))
    backlog = %{parent_id: nil, inbox: false, project_id: section.project_id, section_id: nil}
    ranks = Stream.iterate(Outline.rank_last(user, backlog), &Rank.between(&1, nil))

    (Enum.zip(to_do, ranks) ++ for(task <- resolved, do: {task, task.rank}))
    |> Enum.each(fn {task, rank} ->
      Changes.cascade(user, command_id, "task", task.id, fn ->
        changeset = Task.unfile_changeset(task, rank)
        {:ok, Repo.update!(changeset), changeset}
      end)
    end)

    changeset = Section.discard_changeset(section)
    {:ok, Repo.update!(changeset), changeset}
  end

  @doc """
  Whether `section_id` names a live section of the user's in `project_id`.
  """
  def live_in_project?(%User{} = user, section_id, project_id) do
    user
    |> live_sections(project_id)
    |> where([s], s.id == ^section_id)
    |> Repo.exists?()
  end

  defp live_sections(user, project_id) do
    where(Section, [s], s.user_id == ^user.id and s.project_id == ^project_id)
    |> where([s], is_nil(s.discarded_at))
  end

  # The project is locked, so two sections added at once cannot both take
  # the last place under the cap.
  defp live_project(_user, %Ecto.Changeset{valid?: false} = changeset), do: {:error, changeset}

  defp live_project(user, changeset) do
    project_id = Ecto.Changeset.get_field(changeset, :project_id)

    with %Project{} = project <- Projects.get_project(user, project_id),
         %Project{} = locked <-
           Repo.one(from p in Project, where: p.id == ^project.id, lock: "FOR UPDATE") do
      {:ok, locked}
    else
      nil -> {:error, Ecto.Changeset.add_error(changeset, :project_id, "must belong to you")}
    end
  end

  defp room_for_one(user, project) do
    if Repo.aggregate(live_sections(user, project.id), :count) < @max_per_project,
      do: :ok,
      else: {:error, :too_many_sections}
  end

  defp put_new_rank(changeset, user, project_id) do
    if Ecto.Changeset.get_field(changeset, :rank) do
      changeset
    else
      last =
        user
        |> live_sections(project_id)
        |> select([s], max(s.rank))
        |> Repo.one()

      Ecto.Changeset.put_change(changeset, :rank, Rank.between(last, nil))
    end
  end

  defp rank_after(user, section, nil) do
    first =
      user
      |> live_sections(section.project_id)
      |> where([s], s.id != ^section.id)
      |> select([s], min(s.rank))
      |> Repo.one()

    {:ok, Rank.between(nil, first)}
  end

  defp rank_after(user, section, after_id) do
    siblings = user |> live_sections(section.project_id) |> where([s], s.id != ^section.id)

    with {:ok, after_id} <- Ecto.UUID.cast(after_id),
         %Section{rank: rank} <- Repo.one(where(siblings, [s], s.id == ^after_id)) do
      next = siblings |> where([s], s.rank > ^rank) |> select([s], min(s.rank)) |> Repo.one()
      {:ok, Rank.between(rank, next)}
    else
      _ -> {:error, :not_a_sibling}
    end
  end

  # Names are compared as the user reads them, ignoring case.
  defp unique_name(changeset, user, project_id, opts) do
    name = Ecto.Changeset.get_change(changeset, :name)

    if opts[:unique_name] && is_binary(name) && name_used?(user, project_id, name, changeset) do
      Ecto.Changeset.add_error(changeset, :name, "is already used here")
    else
      changeset
    end
  end

  defp name_used?(user, project_id, name, changeset) do
    user
    |> live_sections(project_id)
    |> where([s], fragment("lower(?) = lower(?)", s.name, ^name))
    |> then(fn query ->
      case changeset.data.id do
        nil -> query
        id -> where(query, [s], s.id != ^id)
      end
    end)
    |> Repo.exists?()
  end
end
