defmodule Marskal.Imports.Graph do
  @moduledoc false

  alias Marskal.Imports.SectionNode

  defstruct [
    :source,
    folders: [],
    projects: [],
    sections: [],
    tasks: [],
    tags: [],
    skipped_rows: 0
  ]

  @folder_samples 50

  @doc """
  Keeps the sections an import can create: those of a project in the
  graph, at most `Marskal.Sections.max_per_project/0` of each, in rank
  order. A root task in a section past that goes to the backlog and is
  marked Missing section; any other task is not filed in one (ADR 0041).
  Run before `Marskal.Imports.Problems.mark/2`.
  """
  def fit_sections(%__MODULE__{} = graph) do
    projects = MapSet.new(graph.projects, & &1.source_id)
    placed = Enum.filter(graph.sections, &MapSet.member?(projects, &1.project_source_id))

    room =
      placed
      |> Enum.group_by(& &1.project_source_id)
      |> Enum.flat_map(fn {_project, nodes} ->
        nodes |> Enum.sort_by(& &1.rank) |> Enum.take(Marskal.Sections.max_per_project())
      end)
      |> MapSet.new(& &1.source_id)

    {kept, cut} = Enum.split_with(placed, &MapSet.member?(room, &1.source_id))
    by_id = Map.new(kept, &{&1.source_id, &1})
    cut = Map.new(cut, &{&1.source_id, &1})

    %{graph | sections: kept, tasks: Enum.map(graph.tasks, &file_task(&1, by_id, cut))}
  end

  defp file_task(%{section_source_id: nil} = task, _by_id, _cut), do: task

  defp file_task(task, by_id, cut) do
    root? = is_nil(task.parent_source_id) and not is_nil(task.project_source_id)

    case {by_id[task.section_source_id], cut[task.section_source_id]} do
      {%SectionNode{project_source_id: project}, _}
      when root? and project == task.project_source_id ->
        task

      {nil, %SectionNode{project_source_id: project, name: name}}
      when root? and project == task.project_source_id ->
        %{
          task
          | section_source_id: nil,
            problems: task.problems ++ [{:missing_section, "Section", name}]
        }

      _ ->
        %{task | section_source_id: nil}
    end
  end

  def stats(%__MODULE__{} = graph) do
    samples =
      (Enum.map(graph.projects, & &1.title) ++ Enum.map(graph.tasks, & &1.title))
      |> Enum.filter(&(is_binary(&1) and &1 != ""))
      |> Enum.take(8)

    %{
      "folders" => length(graph.folders),
      "projects" => length(graph.projects),
      "sections" => length(graph.sections),
      "tasks" => length(graph.tasks),
      "tags" => length(graph.tags),
      "inbox" => Enum.count(graph.tasks, & &1.inbox),
      "samples" => samples,
      "problems" =>
        Enum.count(graph.projects ++ graph.tasks, fn node ->
          Enum.any?(node.tag_source_ids, &Marskal.Imports.Problems.problem_tag?/1)
        end),
      "folder_problems" =>
        for(
          folder <- graph.folders,
          folder.problems != [],
          do: %{"name" => folder.name, "fields" => folder.problems}
        )
        |> Enum.take(@folder_samples),
      "skipped_rows" => graph.skipped_rows
    }
  end
end
