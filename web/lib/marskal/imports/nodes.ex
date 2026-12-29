defmodule Marskal.Imports.Folder do
  @moduledoc false
  # problems names what a folder could not keep, for the import summary. A
  # project or task lists `{problem, label, value}` (`Marskal.Imports.Problems`).
  # rank is the source's sibling order, shared with the projects beside it.
  defstruct [:source_id, :name, :parent_source_id, :dropped, rank: 0, extras: %{}, problems: []]
end

defmodule Marskal.Imports.ProjectNode do
  @moduledoc false
  defstruct [
    :source_id,
    :title,
    :notes,
    :url,
    :folder_source_id,
    :state,
    :defer_until,
    :planned,
    :due,
    # "list" or "board" (ADR 0041); nil keeps the default.
    :layout,
    :resolved_at,
    # As on a task node: the project becomes the series' first occurrence.
    :recurrence,
    deferred_indefinitely: false,
    tag_source_ids: [],
    flagged: false,
    # The source's sibling order, shared with the folders beside it.
    rank: 0,
    extras: %{},
    problems: [],
    # Merged fields the source gave a value that could not be read.
    unread: []
  ]
end

defmodule Marskal.Imports.TaskNode do
  @moduledoc false
  defstruct [
    :source_id,
    :title,
    :notes,
    :url,
    :inbox,
    :project_source_id,
    :parent_source_id,
    # A section of the task's project, for a root task (ADR 0041).
    :section_source_id,
    :state,
    :defer_until,
    :planned,
    :due,
    :resolved_at,
    # The series attrs of a repeat the source's rule was read into, if any
    # (ADR 0007). The task becomes its first occurrence.
    :recurrence,
    deferred_indefinitely: false,
    tag_source_ids: [],
    flagged: false,
    extras: %{},
    problems: [],
    # Merged fields the source gave a value that could not be read.
    unread: []
  ]
end

defmodule Marskal.Imports.TagNode do
  @moduledoc false
  # rank is the source's sibling order; siblings are created in that order.
  defstruct [:source_id, :name, :parent_source_id, :state, rank: 0, extras: %{}]
end

defmodule Marskal.Imports.SectionNode do
  @moduledoc false
  # A section of the project `project_source_id` (ADR 0041). rank is the
  # source's order among that project's sections.
  defstruct [:source_id, :name, :project_source_id, rank: 0, extras: %{}]
end
