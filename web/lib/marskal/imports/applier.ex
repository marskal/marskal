defmodule Marskal.Imports.Applier do
  @moduledoc """
  Writes a parsed graph for the batch's user.

  Each new record is one command, created in its final state. A source id
  already imported by this user is updated by a three-way merge
  (`Marskal.Imports.Merge`): what the source changed since it was last
  imported is applied, unless the user changed that field too. An item the
  user deleted is imported again, as a new record. A tag whose name is already used under the
  same parent, by the user or by another tag in the backup, is not created
  again; its tasks get the existing tag (ADR 0005), and an import never
  updates it. The uploaded payload is dropped once the batch is applied or
  has failed.

  A task whose source repeats in a form the adapter read becomes the
  first occurrence of a new series (ADR 0007), on import or re-import,
  unless it is in a series already. Once it is, the series owns its
  dates: Todoist moves a repeating task's date when it is done there, and
  a re-import does not carry that over.

  Sections are made in each project in source order, and a root task is
  filed in its own. A section the user removed is not made again
  (ADR 0013).
  """

  import Ecto.Query

  alias Marskal.Changes.Change
  alias Marskal.Dates
  alias Marskal.ImportItem
  alias Marskal.Imports
  alias Marskal.Imports.Merge
  alias Marskal.Imports.OmnifocusAdapter
  alias Marskal.Imports.TaskpaperAdapter
  alias Marskal.Imports.TodoistAdapter
  alias Marskal.Imports.TrelloAdapter
  alias Marskal.ProjectFolders
  alias Marskal.ProjectFolders.ProjectFolder
  alias Marskal.Projects
  alias Marskal.Recurrence
  alias Marskal.Recurrence.Series
  alias Marskal.Repo
  alias Marskal.Sections
  alias Marskal.Sections.Section
  alias Marskal.Tags
  alias Marskal.Tasks

  # What picks out a task's siblings (`Marskal.Tasks.Outline.group/1`).
  @group [:parent_id, :inbox, :project_id, :section_id]

  @kinds %{"folders" => 0, "projects" => 0, "sections" => 0, "tasks" => 0, "tags" => 0}

  def call(batch) do
    batch = batch |> Repo.preload(:user) |> Imports.load_payload()

    try do
      with {:ok, applied} <- apply_graph(batch) do
        Marskal.Changes.broadcast(batch.user, "import_batch", batch.id)
        {:ok, applied}
      end
    rescue
      # reach:disable-next-line bare_rescue -- whatever stops an import, the user sees it failed
      error ->
        {:error, mark_failed(batch, error)}
    end
  end

  defp apply_graph(batch) do
    graph = graph_for(batch)

    Repo.transaction(fn ->
      acc = %{
        ids: %{},
        # Each section the import placed, by id, with its project id.
        sections: %{},
        created: @kinds,
        updated: @kinds,
        skipped: @kinds,
        kept: [],
        kept_count: 0,
        recreated: 0,
        source_tag_ids: MapSet.new(),
        existing: existing_items(batch),
        tail: %{}
      }

      acc =
        graph.tags
        |> by_level()
        |> Enum.reduce(acc, &apply_tag(batch, &1, &2))

      acc = %{acc | source_tag_ids: source_tag_ids(acc)}

      acc =
        graph.folders
        |> folder_outline(graph.projects)
        |> Enum.reduce(acc, fn
          {:folder, node}, acc -> apply_folder(batch, node, acc)
          {:project, node}, acc -> apply_project(batch, node, acc)
        end)

      acc =
        graph.sections
        |> Enum.sort_by(& &1.rank)
        |> Enum.reduce(acc, &apply_section(batch, &1, &2))

      acc =
        graph.tasks
        |> outline_order()
        |> Enum.reduce(acc, &apply_task(batch, &1, &2))

      batch
      |> Ecto.Changeset.change(%{
        status: :applied,
        stats:
          Map.merge(batch.stats || %{}, %{
            "created" => acc.created,
            "updated" => acc.updated,
            "skipped" => acc.skipped,
            "kept" => acc.kept_count,
            "recreated" => acc.recreated,
            "kept_samples" => acc.kept
          }),
        error_message: nil
      })
      |> Ecto.Changeset.force_change(:payload, nil)
      |> Repo.update!()
    end)
  end

  defp mark_failed(batch, error) do
    message = "Import failed: #{Exception.message(error)}" |> String.slice(0, 1000)

    batch
    |> Ecto.Changeset.change(%{status: :failed, error_message: message})
    |> Ecto.Changeset.force_change(:payload, nil)
    |> Repo.update!()
  end

  defp graph_for(%{source: "todoist"} = batch), do: TodoistAdapter.parse(batch.payload)
  defp graph_for(%{source: "trello"} = batch), do: TrelloAdapter.parse(batch.payload)

  defp graph_for(%{source: "taskpaper"} = batch),
    do: TaskpaperAdapter.parse(batch.payload, kind_of: Imports.kind_of(batch))

  defp graph_for(batch), do: OmnifocusAdapter.parse(batch.payload, filename: batch.filename)

  # Every tag an import from this source has mapped to.
  defp source_tag_ids(acc) do
    acc.existing
    |> Map.values()
    |> Enum.map(& &1.tag_id)
    |> Enum.reject(&is_nil/1)
    |> MapSet.new()
  end

  defp existing_items(batch) do
    ImportItem
    |> where([i], i.user_id == ^batch.user_id and i.source == ^batch.source)
    |> Repo.all()
    |> Map.new(&{&1.source_id, &1})
  end

  # Folders and projects as one outline: each folder right before what it
  # holds, and the folders and projects of one folder in source rank order.
  # A new one goes last among its siblings, so this order is the sidebar's.
  # A folder in a parent cycle starts its own walk at the top, where
  # `parents_first/1` would cut it.
  defp folder_outline(folders, projects) do
    known = MapSet.new(folders, & &1.source_id)
    parent = fn id -> if MapSet.member?(known, id), do: id end

    children =
      (Enum.map(folders, &{parent.(&1.parent_source_id), {:folder, &1}}) ++
         Enum.map(projects, &{parent.(&1.folder_source_id), {:project, &1}}))
      |> Enum.with_index()
      |> Enum.sort_by(fn {{_parent, {_kind, node}}, index} -> {node.rank, index} end)
      |> Enum.group_by(fn {{parent, _item}, _index} -> parent end, fn {{_, item}, _} -> item end)

    {ordered, seen} = walk_folders(nil, children, {[], MapSet.new()})

    {ordered, _seen} =
      folders
      |> parents_first()
      |> Enum.reduce({ordered, seen}, fn node, {_, seen} = acc ->
        if MapSet.member?(seen, node.source_id),
          do: acc,
          else: walk_folders(node, children, acc)
      end)

    Enum.reverse(ordered)
  end

  defp walk_folders(nil, children, acc), do: walk_children(nil, children, acc)

  defp walk_folders(folder, children, {ordered, seen}) do
    walk_children(
      folder.source_id,
      children,
      {[{:folder, folder} | ordered], MapSet.put(seen, folder.source_id)}
    )
  end

  defp walk_children(parent_id, children, acc) do
    children
    |> Map.get(parent_id, [])
    |> Enum.reduce(acc, fn
      {:project, _node} = item, {ordered, seen} ->
        {[item | ordered], seen}

      {:folder, node}, {_, seen} = acc ->
        if MapSet.member?(seen, node.source_id),
          do: acc,
          else: walk_folders(node, children, acc)
    end)
  end

  # Depth-first on the parent link, so a parent is created before its
  # children. A parent cycle in the source is cut where it closes.
  defp parents_first(folders) do
    by_id = Map.new(folders, &{&1.source_id, &1})

    {ordered, _seen} =
      Enum.reduce(folders, {[], MapSet.new()}, &visit(&1, by_id, &2, MapSet.new()))

    Enum.reverse(ordered)
  end

  # Level by level, siblings in source rank order, so every parent is
  # created before its children and new tags keep the source's order.
  defp by_level(tags) do
    {levels, _} =
      tags
      |> parents_first()
      |> Enum.map_reduce(%{}, fn node, depths ->
        depth = if d = depths[node.parent_source_id], do: d + 1, else: 0
        {{depth, node}, Map.put(depths, node.source_id, depth)}
      end)

    levels
    |> Enum.sort_by(fn {depth, node} -> {depth, node.rank} end)
    |> Enum.map(&elem(&1, 1))
  end

  # Each task right before its subtasks, siblings in source order, so a
  # parent is created first and its subtasks keep their order below it. A
  # parent that is not a task in the graph, such as an OmniFocus project,
  # leaves the task at the top; a parent cycle is cut where the walk meets it.
  defp outline_order(tasks) do
    ids = MapSet.new(tasks, & &1.source_id)

    tasks =
      Enum.map(tasks, fn node ->
        if MapSet.member?(ids, node.parent_source_id) and node.parent_source_id != node.source_id,
          do: node,
          else: %{node | parent_source_id: nil}
      end)

    children = Enum.group_by(tasks, & &1.parent_source_id)

    {ordered, _seen} =
      Enum.reduce(tasks, {[], MapSet.new()}, fn node, {_ordered, seen} = acc ->
        cond do
          MapSet.member?(seen, node.source_id) -> acc
          is_nil(node.parent_source_id) -> walk_outline(node, children, acc)
          true -> acc
        end
      end)

    # What no top-level task reached is in a cycle: its first task goes on top.
    {ordered, _seen} =
      Enum.reduce(tasks, {ordered, MapSet.new(ordered, & &1.source_id)}, fn node,
                                                                            {_, seen} = acc ->
        if MapSet.member?(seen, node.source_id),
          do: acc,
          else: walk_outline(%{node | parent_source_id: nil}, children, acc)
      end)

    Enum.reverse(ordered)
  end

  defp walk_outline(node, children, {ordered, seen}) do
    acc = {[node | ordered], MapSet.put(seen, node.source_id)}

    children
    |> Map.get(node.source_id, [])
    |> Enum.reduce(acc, fn child, {_, seen} = acc ->
      if MapSet.member?(seen, child.source_id), do: acc, else: walk_outline(child, children, acc)
    end)
  end

  defp visit(node, by_id, {ordered, seen} = acc, path) do
    if MapSet.member?(seen, node.source_id) or MapSet.member?(path, node.source_id) do
      acc
    else
      {ordered, seen} =
        case Map.get(by_id, node.parent_source_id) do
          nil -> {ordered, seen}
          parent -> visit(parent, by_id, {ordered, seen}, MapSet.put(path, node.source_id))
        end

      {[node | ordered], MapSet.put(seen, node.source_id)}
    end
  end

  defp apply_tag(batch, node, acc) do
    with %ImportItem{tag_id: id} = item <- Map.get(acc.existing, node.source_id),
         %Tags.Tag{} = tag <- Tags.get_tag(batch.user, id) do
      acc |> put_id(node, id) |> update_tag(batch, node, item, tag)
    else
      _ ->
        user = batch.user
        name = clip(node.name, 200)
        parent_id = live_tag_parent(user, acc, node)

        # Look first: a failed insert would abort the import's transaction.
        case Tags.find_tag(user, parent_id, name) do
          %Tags.Tag{} = existing ->
            # The user's own tag: used, never updated by an import.
            acc
            |> record!(batch, :tag, node, %{tag_id: existing.id}, nil)
            |> put_id(node, existing.id)
            |> count(:skipped, "tags")

          nil ->
            attrs = %{"name" => name, "parent_id" => parent_id, "state" => node.state}
            {:ok, tag} = Tags.create_tag(user, attrs, Ecto.UUID.generate(version: 7))

            acc
            |> record!(batch, :tag, node, %{tag_id: tag.id}, Merge.snapshot(:tag, tag))
            |> put_id(node, tag.id)
            |> count(:created, "tags")
        end
    end
  end

  # A parent the user has since deleted means the tag goes to the top.
  defp live_tag_parent(user, acc, node) do
    parent_id = acc.ids[node.parent_source_id]
    if parent_id && Tags.get_tag(user, parent_id), do: parent_id
  end

  # Only a tag the import created has a base; one it reused from the user
  # is left alone. Before bases were stored, a tag the import created was
  # inserted just before its item.
  defp update_tag(acc, batch, node, item, tag) do
    base =
      cond do
        is_map(item.fields) -> item.fields
        DateTime.diff(item.inserted_at, tag.inserted_at) in 0..5 -> base_from_feed(:tag, tag.id)
        true -> nil
      end

    if base do
      incoming = %{
        "name" => clip(node.name, 200) |> String.trim() |> String.normalize(:nfc),
        "parent_id" => live_tag_parent(batch.user, acc, node),
        "state" => to_string(node.state)
      }

      {patch, kept} = Merge.fields(:tag, base, Merge.snapshot(:tag, tag), incoming)

      # A name taken by another tag would fail the whole import.
      {patch, kept} =
        if Map.has_key?(patch, "name") and
             name_taken?(
               batch.user,
               tag,
               Map.get(patch, "parent_id", tag.parent_id),
               patch["name"]
             ),
           do: {Map.delete(patch, "name"), kept ++ ["name"]},
           else: {patch, kept}

      {patch, kept} =
        applicable(
          :tag,
          patch,
          kept,
          Tags.Tag.update_changeset(tag, batch.user, patch, fn _ -> "V" end)
        )

      if patch != %{},
        do: {:ok, _} = Tags.update_tag(batch.user, tag.id, patch, Ecto.UUID.generate(version: 7))

      acc
      |> store_base!(item, incoming)
      |> outcome(node.name, "tags", patch != %{}, kept)
    else
      count(acc, :skipped, "tags")
    end
  end

  defp name_taken?(user, tag, parent_id, name) do
    case Tags.find_tag(user, parent_id, name) do
      %Tags.Tag{id: id} -> id != tag.id
      nil -> false
    end
  end

  defp tag_all!(user, kind, owner_id, tag_ids) do
    Enum.flat_map(tag_ids, fn tag_id ->
      result =
        case kind do
          :task -> Tags.tag_task(user, owner_id, tag_id, Ecto.UUID.generate(version: 7))
          :project -> Tags.tag_project(user, owner_id, tag_id, Ecto.UUID.generate(version: 7))
        end

      # A tag the user deleted since an earlier import is left off.
      case result do
        {:ok, _} -> [tag_id]
        {:error, :not_found} -> []
      end
    end)
  end

  defp untag_all!(user, kind, owner_id, tag_ids) do
    for tag_id <- tag_ids do
      {:ok, _} =
        case kind do
          :task -> Tags.untag_task(user, owner_id, tag_id, Ecto.UUID.generate(version: 7))
          :project -> Tags.untag_project(user, owner_id, tag_id, Ecto.UUID.generate(version: 7))
        end
    end
  end

  defp source_tags(node, acc),
    do: node.tag_source_ids |> Enum.map(&acc.ids[&1]) |> Enum.reject(&is_nil/1) |> Enum.uniq()

  defp apply_folder(batch, node, acc) do
    case resolve(acc, batch, :folder, node, &ProjectFolders.get_folder/2) do
      {:update, item, folder} ->
        acc |> put_id(node, folder.id) |> update_folder(batch, node, item, folder)

      {:adopt, folder} ->
        acc = adopt(acc, batch, :folder, node, folder, &folder_base/1)
        update_folder(acc, batch, node, Map.fetch!(acc.existing, node.source_id), folder)

      :insert ->
        {:ok, folder} =
          ProjectFolders.create_folder(
            batch.user,
            folder_attrs(node, acc),
            Ecto.UUID.generate(version: 7)
          )

        acc
        |> record!(
          batch,
          :folder,
          node,
          %{project_folder_id: folder.id},
          Merge.snapshot(:folder, folder)
        )
        |> put_id(node, folder.id)
        |> count(:created, "folders")
    end
  end

  defp folder_attrs(node, acc) do
    %{
      "name" => clip(node.name, 200),
      "parent_id" => acc.ids[node.parent_source_id],
      "state" => if(node.dropped, do: "dropped", else: "active")
    }
  end

  defp update_folder(acc, batch, node, item, folder) do
    user = batch.user
    desired = folder_attrs(node, acc)
    incoming = merged(:folder, ProjectFolder.update_changeset(folder, user, desired))
    base = item.fields || base_from_feed(:folder, folder.id)

    {patch, kept} = Merge.fields(:folder, base, Merge.snapshot(:folder, folder), incoming)

    {patch, kept} =
      applicable(:folder, patch, kept, ProjectFolder.update_changeset(folder, user, patch))

    if patch != %{},
      do:
        {:ok, _} =
          ProjectFolders.update_folder(user, folder.id, patch, Ecto.UUID.generate(version: 7))

    acc
    |> store_base!(item, incoming)
    |> outcome(node.name, "folders", patch != %{}, kept)
  end

  defp apply_project(batch, node, acc) do
    case resolve(acc, batch, :project, node, &Projects.get_project/2) do
      {:update, item, project} ->
        acc |> put_id(node, project.id) |> update_project(batch, node, item, project)

      {:adopt, project} ->
        acc = adopt(acc, batch, :project, node, project, &project_base/1)
        update_project(acc, batch, node, Map.fetch!(acc.existing, node.source_id), project)

      :insert ->
        {:ok, project} =
          Projects.create_project(
            batch.user,
            project_attrs(node, acc, batch.user),
            Ecto.UUID.generate(version: 7)
          )

        tags = tag_all!(batch.user, :project, project.id, source_tags(node, acc))
        base = Merge.snapshot(:project, project) |> Map.put("tag_ids", Enum.sort(tags))
        repeat!(batch.user, project, node)

        acc
        |> record!(batch, :project, node, %{project_id: project.id}, base)
        |> put_id(node, project.id)
        |> count(:created, "projects")
    end
  end

  defp project_attrs(node, acc, user) do
    %{
      "title" => clip(node.title, Tasks.Task.title_max()),
      "notes" => node.notes,
      "url" => node.url,
      "flagged" => node.flagged == true,
      "layout" => node.layout || "list",
      "project_folder_id" => acc.ids[node.folder_source_id],
      "state" => state(node.state)
    }
    |> Map.merge(dates(node, user))
  end

  defp update_project(acc, batch, node, item, project) do
    user = batch.user
    desired = project_attrs(node, acc, user)
    base = item.fields || base_from_feed(:project, project.id)

    incoming =
      :project
      |> merged(Projects.Project.update_changeset(project, desired))
      |> keep_unsaid(:project, batch, base)
      |> keep_unread(node, base)

    {patch, kept} = Merge.fields(:project, base, Merge.snapshot(:project, project), incoming)

    {patch, kept} =
      applicable(:project, patch, kept, Projects.Project.update_changeset(project, patch))

    if patch != %{} do
      {:ok, _} =
        Projects.update_project(user, project.id, patch, Ecto.UUID.generate(version: 7),
          at: desired["resolved_at"]
        )
    end

    repeat!(user, Projects.get_project(user, project.id), node)

    current_tags = live_tag_ids(Tags.ProjectTag, :project_id, project.id)
    tags = source_tags(node, acc)
    {add, remove} = Merge.tags(base_tags(base, current_tags, acc), current_tags, tags)
    tag_all!(user, :project, project.id, add)
    untag_all!(user, :project, project.id, remove)

    acc
    |> store_base!(item, Map.put(incoming, "tag_ids", Enum.sort(tags)))
    |> outcome(node.title, "projects", patch != %{} or add != [] or remove != [], kept)
  end

  # A section the user removed stays removed: removing is how a section
  # goes away (ADR 0041), and its tasks went to the backlog then. One whose
  # project the import made again is made again with it. A project that
  # is full of sections gets no more, and those tasks go to the backlog.
  defp apply_section(batch, node, acc) do
    user = batch.user
    project_id = acc.ids[node.project_source_id]

    existing =
      with %ImportItem{section_id: id} = item when is_binary(id) <-
             Map.get(acc.existing, node.source_id),
           %Section{project_id: ^project_id} = section <- Repo.get_owned(Section, user, id) do
        {item, section}
      end

    case existing do
      _ when is_nil(project_id) ->
        count(acc, :skipped, "sections")

      {item, %Section{discarded_at: nil} = section} ->
        acc |> place_section(node, section) |> update_section(batch, node, item, section)

      {_item, %Section{}} ->
        count(acc, :skipped, "sections")

      _ ->
        if length(Sections.list_sections(user, project_id)) < Sections.max_per_project() do
          attrs = %{"name" => clip(node.name, Section.name_max()), "project_id" => project_id}
          {:ok, section} = Sections.create_section(user, attrs, Ecto.UUID.generate(version: 7))

          acc
          |> record!(batch, :section, node, %{section_id: section.id}, section_base(section))
          |> place_section(node, section)
          |> count(:created, "sections")
        else
          count(acc, :skipped, "sections")
        end
    end
  end

  defp section_base(section), do: Merge.snapshot(:section, section)

  defp place_section(acc, node, section) do
    acc
    |> put_id(node, section.id)
    |> Map.update!(:sections, &Map.put(&1, section.id, section.project_id))
  end

  defp update_section(acc, batch, node, item, section) do
    incoming = %{"name" => node.name |> clip(Section.name_max()) |> String.normalize(:nfc)}
    base = item.fields || base_from_feed(:section, section.id)
    {patch, kept} = Merge.fields(:section, base, section_base(section), incoming)

    if patch != %{} do
      {:ok, _} =
        Sections.update_section(batch.user, section.id, patch, Ecto.UUID.generate(version: 7))
    end

    acc
    |> store_base!(item, incoming)
    |> outcome(node.name, "sections", patch != %{}, kept)
  end

  defp apply_task(batch, node, acc) do
    case resolve(acc, batch, :task, node, &Tasks.get_task/2) do
      {:update, item, task} ->
        acc
        |> put_id(node, task.id)
        |> update_task(batch, node, item, task)
        |> finish_task(batch, task.id)

      {:adopt, task} ->
        acc = adopt(acc, batch, :task, node, task, &task_base/1)
        item = Map.fetch!(acc.existing, node.source_id)

        acc
        |> update_task(batch, node, item, task)
        |> finish_task(batch, task.id)

      :insert ->
        attrs = node |> task_attrs(acc, batch.user) |> put_after(batch, acc)

        {:ok, task} =
          Tasks.create_task(batch.user, attrs, Ecto.UUID.generate(version: 7))

        tags = tag_all!(batch.user, :task, task.id, source_tags(node, acc))
        base = Merge.snapshot(:task, task) |> Map.put("tag_ids", Enum.sort(tags))
        repeat!(batch.user, task, node)

        acc
        |> record!(batch, :task, node, %{task_id: task.id}, base)
        |> put_id(node, task.id)
        |> count(:created, "tasks")
        |> finish_task(batch, task.id)
    end
  end

  # The project wins over a source inbox flag. A project the import did
  # not create leaves the task in the inbox (ADR 0017). A task the source
  # places in No project stays there.
  defp task_attrs(node, acc, user) do
    project_id = node.project_source_id && acc.ids[node.project_source_id]
    parent_id = acc.ids[node.parent_source_id]

    %{
      "title" => clip(node.title, Tasks.Task.title_max()),
      "notes" => node.notes,
      "url" => node.url,
      "flagged" => node.flagged == true,
      "inbox" => inbox?(node, project_id),
      "project_id" => project_id,
      "parent_id" => parent_id,
      "section_id" => section_id(node, acc, project_id, parent_id),
      "state" => state(node.state)
    }
    |> Map.merge(dates(node, user))
  end

  # Only a root task of a project is filed in a section, and only in one
  # the import placed in that project.
  defp section_id(_node, _acc, _project_id, parent_id) when is_binary(parent_id), do: nil

  defp section_id(node, acc, project_id, nil) do
    id = acc.ids[node.section_source_id]
    if project_id && acc.sections[id] == project_id, do: id
  end

  defp inbox?(node, project_id) do
    cond do
      is_binary(project_id) -> false
      is_binary(node.project_source_id) -> true
      node.inbox == false -> false
      true -> true
    end
  end

  # Inbox lists newest first, so a new task lands on top. The previous
  # sibling keeps a TaskPaper file's order. `tail` is the last task placed
  # in each sibling group as it is here, not in the file: the user may have
  # filed or indented a task since.
  defp put_after(attrs, %{source: "taskpaper"}, acc) do
    group = Map.new(@group, &{&1, attrs[Atom.to_string(&1)]})

    case Map.get(acc.tail, tail_key(group)) do
      nil -> attrs
      id -> Map.put(attrs, "after_id", id)
    end
  end

  defp put_after(attrs, _batch, _acc), do: attrs

  defp finish_task(acc, %{source: "taskpaper"} = batch, task_id) do
    task = Tasks.get_task(batch.user, task_id)
    %{acc | tail: Map.put(acc.tail, tail_key(task), task_id)}
  end

  defp finish_task(acc, _batch, _task_id), do: acc

  # A subtask lives where its parent does, so the parent alone is its group.
  defp tail_key(%{parent_id: id}) when is_binary(id), do: id
  defp tail_key(task), do: {task.inbox, task.project_id, task.section_id}

  defp resolve(acc, batch, kind, node, get) do
    case Map.get(acc.existing, node.source_id) do
      %ImportItem{} = item ->
        case fetch_linked(Map.get(item, link_field(kind)), get, batch.user) do
          nil -> :insert
          record -> {:update, item, record}
        end

      nil ->
        adopt_or_insert(batch, node, get)
    end
  end

  defp link_field(:task), do: :task_id
  defp link_field(:project), do: :project_id
  defp link_field(:folder), do: :project_folder_id

  defp fetch_linked(nil, _get, _user), do: nil
  defp fetch_linked(id, get, user), do: get.(user, id)

  # A TaskPaper @id that is one of this user's records links it. The first
  # merge treats the record as it is now as the base, so an unchanged file
  # writes nothing and a changed one writes the file.
  defp adopt_or_insert(%{source: "taskpaper"} = batch, node, get) do
    with {:ok, id} <- Ecto.UUID.cast(node.source_id),
         %{} = record <- get.(batch.user, id) do
      {:adopt, record}
    else
      _ -> :insert
    end
  end

  defp adopt_or_insert(_batch, _node, _get), do: :insert

  defp adopt(acc, batch, kind, node, record, base_fun) do
    acc
    |> put_id(node, record.id)
    |> record!(batch, kind, node, link_ids(kind, record.id), base_fun.(record))
  end

  defp link_ids(:task, id), do: %{task_id: id}
  defp link_ids(:project, id), do: %{project_id: id}
  defp link_ids(:folder, id), do: %{project_folder_id: id}

  defp folder_base(folder), do: Merge.snapshot(:folder, folder)

  defp project_base(project) do
    tags = live_tag_ids(Tags.ProjectTag, :project_id, project.id)
    Merge.snapshot(:project, project) |> Map.put("tag_ids", Enum.sort(tags))
  end

  defp task_base(task) do
    tags = live_tag_ids(Tags.TaskTag, :task_id, task.id)
    Merge.snapshot(:task, task) |> Map.put("tag_ids", Enum.sort(tags))
  end

  defp update_task(acc, batch, node, item, task) do
    user = batch.user
    desired = task_attrs(node, acc, user)
    base = item.fields || base_from_feed(:task, task.id)

    # The changeset leaves the outline to `Tasks`, so the parent and the
    # section go in here.
    incoming =
      merged(:task, Tasks.Task.update_changeset(task, desired))
      |> Map.merge(Map.take(desired, ["parent_id", "section_id"]))
      |> keep_unsaid(:task, batch, base)
      |> keep_unread(node, base)

    {patch, kept} = Merge.fields(:task, base, Merge.snapshot(:task, task), incoming)
    patch = series_dates(task, patch)
    {patch, kept} = applicable(:task, patch, kept, Tasks.Task.update_changeset(task, patch))
    {patch, kept} = placeable(user, task, patch, kept)

    if patch != %{} do
      # A move to another project leaves any section (ADR 0041), so the
      # task is filed in its new project's section once it is there.
      {patch, section} =
        if Map.get(patch, "project_id", task.project_id) != task.project_id and
             is_binary(patch["section_id"]),
           do: {Map.delete(patch, "section_id"), %{"section_id" => patch["section_id"]}},
           else: {patch, nil}

      {:ok, _} =
        Tasks.patch_task(user, task.id, patch, Ecto.UUID.generate(version: 7),
          at: desired["resolved_at"]
        )

      if section,
        do: {:ok, _} = Tasks.patch_task(user, task.id, section, Ecto.UUID.generate(version: 7))
    end

    repeat!(user, Tasks.get_task(user, task.id), node)

    current_tags = live_tag_ids(Tags.TaskTag, :task_id, task.id)
    tags = source_tags(node, acc)
    {add, remove} = Merge.tags(base_tags(base, current_tags, acc), current_tags, tags)
    tag_all!(user, :task, task.id, add)
    untag_all!(user, :task, task.id, remove)

    acc
    |> store_base!(item, Map.put(incoming, "tag_ids", Enum.sort(tags)))
    |> outcome(node.title, "tasks", patch != %{} or add != [] or remove != [], kept)
  end

  # A TaskPaper outline has no way to say a project's layout or a task's
  # section, so it leaves both as they were. A task it moves to another
  # project, or under another task, still leaves its section (ADR 0041).
  defp keep_unsaid(incoming, :project, %{source: "taskpaper"}, base),
    do: Map.merge(incoming, Map.take(base, ["layout"]))

  defp keep_unsaid(incoming, :task, %{source: "taskpaper"}, base) do
    if is_nil(incoming["parent_id"]) and incoming["project_id"] == base["project_id"],
      do: Map.merge(incoming, Map.take(base, ["section_id"])),
      else: incoming
  end

  defp keep_unsaid(incoming, _kind, _batch, _base), do: incoming

  # A value that could not be read does not clear the one from before.
  defp keep_unread(incoming, node, base),
    do: Map.merge(incoming, Map.take(base, node.unread))

  # A parent the user has since put under the task stays where it is.
  defp placeable(_user, _task, %{"parent_id" => nil} = patch, kept), do: {patch, kept}

  defp placeable(user, task, %{"parent_id" => parent_id} = patch, kept) do
    case Tasks.get_task(user, parent_id) do
      %Tasks.Task{} = parent ->
        if Tasks.Outline.within?(parent, task.id),
          do: {Map.delete(patch, "parent_id"), kept ++ ["parent_id"]},
          else: {patch, kept}

      nil ->
        {Map.delete(patch, "parent_id"), kept ++ ["parent_id"]}
    end
  end

  defp placeable(_user, _task, patch, kept), do: {patch, kept}

  @dates ~w(defer_until deferred_indefinitely planned_at due_at)

  # The series moves an occurrence's dates, not the source.
  defp series_dates(%Tasks.Task{series_id: nil}, patch), do: patch
  defp series_dates(_task, patch), do: Map.drop(patch, @dates)

  # The task or project becomes the first occurrence of the rule its
  # source repeats by. A rule that would not take, such as one on a date
  # the user has cleared, is left out: a failed command would undo the
  # whole import.
  defp repeat!(_user, _record, %{recurrence: nil}), do: :ok
  defp repeat!(_user, %{series_id: id}, _node) when is_binary(id), do: :ok
  defp repeat!(_user, %{state: state}, _node) when state != :to_do, do: :ok

  defp repeat!(user, record, %{recurrence: rule}) do
    kind = if match?(%Projects.Project{}, record), do: "project", else: "task"
    changeset = Series.create_changeset(%Series{}, user, Map.put(rule, "kind", kind))
    series = Ecto.Changeset.apply_changes(changeset)

    if changeset.valid? and Map.fetch!(record, Series.anchor_field(series)) do
      command = Ecto.UUID.generate(version: 7)

      {:ok, _series} =
        case kind do
          "task" -> Recurrence.repeat_task(user, record.id, rule, command)
          "project" -> Recurrence.repeat_project(user, record.id, rule, command)
        end
    end

    :ok
  end

  # The fields as the changeset would store them, so they compare with
  # what is stored.
  defp merged(kind, changeset),
    do: Merge.snapshot(kind, Ecto.Changeset.apply_changes(changeset))

  # A field that would not validate, such as a folder move into its own
  # subtree, is kept as the user has it rather than failing the import.
  defp applicable(_kind, patch, kept, %Ecto.Changeset{valid?: true}), do: {patch, kept}

  defp applicable(kind, patch, kept, changeset) do
    bad = MapSet.new(changeset.errors, fn {field, _} -> Atom.to_string(field) end)

    {patch, dropped} =
      Enum.reduce(Merge.groups(kind), {patch, []}, fn group, {patch, dropped} ->
        if Enum.any?(group, &MapSet.member?(bad, &1)) and Map.has_key?(patch, hd(group)),
          do: {Map.drop(patch, group), [hd(group) | dropped]},
          else: {patch, dropped}
      end)

    {patch, kept ++ Enum.reverse(dropped)}
  end

  # Before bases were stored: the import's insert, over the defaults it
  # left out.
  defp base_from_feed(kind, id) do
    {type, struct} =
      case kind do
        :task -> {"task", %Tasks.Task{}}
        :project -> {"project", %Projects.Project{}}
        :folder -> {"project_folder", %ProjectFolder{}}
        :section -> {"section", %Section{}}
        :tag -> {"tag", %Tags.Tag{}}
      end

    patch =
      Change
      |> where([c], c.entity_type == ^type and c.entity_id == ^id)
      |> order_by([c], asc: c.id)
      |> limit(1)
      |> select([c], c.patch)
      |> Repo.one()

    Map.merge(Merge.snapshot(kind, struct), Map.take(patch || %{}, Merge.fields(kind)))
  end

  # Without a stored base, the source's tags the item has now stand in for
  # the ones the import set.
  defp base_tags(%{"tag_ids" => ids}, _current, _acc), do: ids

  defp base_tags(_base, current, acc),
    do: Enum.filter(current, &MapSet.member?(acc.source_tag_ids, &1))

  defp live_tag_ids(schema, owner_field, owner_id) do
    schema
    |> where([l], field(l, ^owner_field) == ^owner_id and is_nil(l.discarded_at))
    |> select([l], l.tag_id)
    |> Repo.all()
  end

  defp store_base!(acc, item, fields) do
    item = item |> ImportItem.changeset(%{fields: fields}) |> Repo.update!()
    %{acc | existing: Map.put(acc.existing, item.source_id, item)}
  end

  @kept_samples 50

  defp outcome(acc, title, kind, changed?, kept) do
    acc = count(acc, if(changed?, do: :updated, else: :skipped), kind)

    if kept == [] do
      acc
    else
      sample = %{"kind" => kind, "title" => to_string(title), "fields" => kept}
      kept_list = if length(acc.kept) < @kept_samples, do: acc.kept ++ [sample], else: acc.kept
      %{acc | kept: kept_list, kept_count: acc.kept_count + 1}
    end
  end

  # Source dates are read in the user's zone when they carry none. A value
  # that does not parse is left out; the item keeps its source row. An
  # indefinite defer wins over a defer date (ADR 0006).
  defp dates(node, user) do
    zone = Marskal.Accounts.timezone(user)

    %{
      "deferred_indefinitely" => node.deferred_indefinitely == true,
      "defer_until" =>
        if(node.deferred_indefinitely, do: nil, else: parse(node.defer_until, :defer_until, zone)),
      "planned_at" => parse(node.planned, :planned_at, zone),
      "due_at" => parse(node.due, :due_at, zone),
      "resolved_at" =>
        if(state(node.state) != "to_do", do: parse(node.resolved_at, :resolved_at, zone))
    }
  end

  defp parse(value, field, zone), do: Dates.parse_source(value, field, zone)

  defp state(state) when state in ["done", "dropped"], do: state
  defp state(_state), do: "to_do"

  defp put_id(acc, node, id), do: %{acc | ids: Map.put(acc.ids, node.source_id, id)}

  defp count(acc, bucket, kind) do
    Map.update!(acc, bucket, &Map.update!(&1, kind, fn n -> n + 1 end))
  end

  defp clip(nil, _max), do: "Untitled"

  defp clip(text, max) do
    case text |> to_string() |> String.trim() |> String.slice(0, max) do
      "" -> "Untitled"
      clipped -> clipped
    end
  end

  # An item whose record the user deleted is imported again as a new
  # record, on the same item row; the tombstone stays as it was.
  defp record!(acc, batch, kind, node, links, fields) do
    attrs =
      Map.merge(links, %{
        import_batch_id: batch.id,
        user_id: batch.user_id,
        source: batch.source,
        kind: kind,
        source_id: node.source_id,
        extras: node.extras || %{},
        fields: fields
      })

    {item, acc} =
      case Map.get(acc.existing, node.source_id) do
        %ImportItem{} = deleted ->
          {deleted |> ImportItem.changeset(attrs) |> Repo.update!(),
           %{acc | recreated: acc.recreated + 1}}

        nil ->
          {%ImportItem{} |> ImportItem.changeset(attrs) |> Repo.insert!(), acc}
      end

    %{acc | existing: Map.put(acc.existing, node.source_id, item)}
  end
end
