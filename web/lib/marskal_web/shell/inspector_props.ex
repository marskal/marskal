defmodule MarskalWeb.Shell.InspectorProps do
  @moduledoc """
  The inspector's props: the selected task, project, folder, or tag as the
  inspector shows it (`MarskalWeb.InspectorPanel`), as plain maps. Dates
  are formatted here, in the user's zone and locale (ADR 0027); what a
  record inherits (dates, tags, flag) is derived here too.

  Also what the inspector asks for while the user works in it, which the
  server answers because it holds the rule: tag and location suggestions,
  what typed dates read as (ADR 0032), and the calendar's months.
  """

  use Gettext, backend: MarskalWeb.Gettext

  alias Marskal.Dates
  alias Marskal.GoTo
  alias Marskal.ProjectFolders
  alias Marskal.ProjectFolders.ProjectFolder
  alias Marskal.Projects
  alias Marskal.Projects.Project
  alias Marskal.Tags
  alias Marskal.Tags.Tag
  alias Marskal.Tags.Tree
  alias Marskal.Tasks
  alias Marskal.Tasks.Task
  alias MarskalWeb.DateFields
  alias MarskalWeb.ReviewIntervals

  @doc "The change events that may change the inspector."
  def events, do: MarskalWeb.Shell.all_events()

  @doc """
  The inspector for `selection` (`%{type: :task, id: id}`), or nil when
  nothing is selected, or the record is gone or not the user's.
  """
  def build(_user, nil), do: nil

  def build(user, selection) do
    case load(user, selection) do
      nil -> nil
      record -> props(user, record)
    end
  end

  @doc "The selected record, if it is the user's and live."
  def load(user, %{type: type, id: id}) when is_binary(id) do
    if match?({:ok, _}, Ecto.UUID.cast(id)), do: get(user, type, id)
  end

  def load(_user, _selection), do: nil

  defp get(user, :task, id), do: Tasks.get_task(user, id)
  defp get(user, :project, id), do: Projects.get_project(user, id)
  defp get(user, :folder, id), do: ProjectFolders.get_folder(user, id)
  defp get(user, :tag, id), do: Tags.get_tag(user, id)
  defp get(_user, _type, _id), do: nil

  @doc "The inspector for a loaded record."
  def props(user, %Task{} = task) do
    zone = Marskal.Accounts.timezone(user)
    tree = Tags.tree(user)
    [entries] = Map.values(Tags.effective_tags(user, [task], tree))
    project = task.project_id && Projects.get_project(user, task.project_id)
    inherited = Tasks.effective_dates(user, [task])[task.id]

    %{
      type: :task,
      id: task.id,
      title: task.title,
      url: task.url,
      url_safe: Marskal.Url.safe?(task.url),
      notes: task.notes || "",
      notes_html: notes_html(task.notes),
      state: task.state,
      resolved_above: resolved_above?(user, task),
      flagged: task.flagged,
      flagged_by_project: flagged_by_project?(task, project),
      series_open: is_binary(task.series_id) and task.state == :to_do,
      location: %{value: location_value(task), text: location_text(task, project)},
      parent: parent_props(user, task),
      tags: %{
        direct: for(%{tag: tag, inherited: false} <- entries, do: tag_props(tag)),
        inherited: for(%{tag: tag, inherited: true} <- entries, do: tag_props(tag))
      },
      dates: dates(task, zone, inherited),
      meta: meta(task, zone),
      repeat: MarskalWeb.Shell.RepeatProps.build(user, :task, task)
    }
  end

  def props(user, %Project{} = project) do
    zone = Marskal.Accounts.timezone(user)
    tree = Tags.tree(user)

    %{
      type: :project,
      id: project.id,
      title: project.title,
      url: project.url,
      url_safe: Marskal.Url.safe?(project.url),
      notes: project.notes || "",
      notes_html: notes_html(project.notes),
      state: project.state,
      flagged: project.flagged,
      series_open: is_binary(project.series_id) and project.state == :to_do,
      folder_id: project.project_folder_id,
      folders:
        for(folder <- ProjectFolders.list_all(user), do: %{id: folder.id, name: folder.name}),
      tags: %{
        direct: Enum.map(Tags.project_tags(user, project, tree), &tag_props/1),
        inherited: []
      },
      dates: dates(project, zone, nil),
      review: review(project, zone),
      meta: meta(project, zone),
      repeat: MarskalWeb.Shell.RepeatProps.build(user, :project, project)
    }
  end

  def props(user, %ProjectFolder{} = folder) do
    zone = Marskal.Accounts.timezone(user)
    folders = ProjectFolders.list_all(user)
    excluded = MapSet.new([folder.id | descendant_ids(folders, folder.id)])

    %{
      type: :folder,
      id: folder.id,
      name: folder.name,
      state: folder.state,
      parent_id: folder.parent_id,
      parents:
        for(
          option <- folders,
          not MapSet.member?(excluded, option.id),
          do: %{id: option.id, name: option.name}
        ),
      meta: meta(folder, zone)
    }
  end

  def props(user, %Tag{} = tag) do
    zone = Marskal.Accounts.timezone(user)
    tree = Tags.tree(user)
    excluded = MapSet.new(Tree.subtree_ids(tree, tag.id))

    %{
      type: :tag,
      id: tag.id,
      name: tag.name,
      state: tag.state,
      parent_id: tag.parent_id,
      parents:
        for(
          option <- visible_tags(tree),
          not MapSet.member?(excluded, option.id),
          do: tag_props(option)
        ),
      meta: meta(tag, zone)
    }
  end

  @doc """
  The inspector for a new task not saved yet (ADR 0031), as
  `MarskalWeb.InspectorPanel`'s draft: the task form, filled in with
  where it will be saved. `place` is what the list files it under:
  `"project_id"`, `"inbox"`, `"parent_id"`, and `"tag_ids"`. A parent
  wins over the location given, as a subtask lives where its parent does.
  Only the user's own records count; another id is left out. The client
  names the task, so `id` is nil here.
  """
  def draft(user, place) when is_map(place) do
    zone = Marskal.Accounts.timezone(user)
    tree = Tags.tree(user)
    {task, parent, project} = draft_place(user, place)
    tag_ids = for id <- List.wrap(place["tag_ids"]), is_binary(id), do: id

    %{
      type: :task,
      id: nil,
      title: "",
      url: nil,
      url_safe: false,
      notes: "",
      notes_html: nil,
      state: :to_do,
      resolved_above: false,
      flagged: false,
      flagged_by_project: project != nil and project.flagged,
      series_open: false,
      location: %{value: location_value(task), text: location_text(task, project)},
      parent: parent && %{id: parent.id, title: parent.title},
      tags: %{
        direct: for(tag <- Tree.all(tree), tag.id in tag_ids, do: tag_props(tag)),
        inherited:
          if(project,
            do: Enum.map(Tags.project_tags(user, project, tree), &tag_props/1),
            else: []
          )
      },
      dates: dates(task, zone, nil),
      meta: %{created: nil, updated: nil, resolved: nil},
      repeat: nil
    }
  end

  # The unsaved task, with the user's own parent and project, if any.
  defp draft_place(user, place) do
    parent = owned(place["parent_id"], &Tasks.get_task(user, &1))

    {inbox, project_id} =
      case parent do
        %Task{} -> {parent.inbox, parent.project_id}
        nil -> {place["inbox"] == true, place["project_id"]}
      end

    project = owned(project_id, &Projects.get_project(user, &1))
    {%Task{inbox: inbox and is_nil(project), project_id: project && project.id}, parent, project}
  end

  defp owned(id, get) when is_binary(id) do
    if match?({:ok, _}, Ecto.UUID.cast(id)), do: get.(id)
  end

  defp owned(_id, _get), do: nil

  defp notes_html(notes) when is_binary(notes) and notes != "", do: Marskal.Notes.html(notes)
  defp notes_html(_notes), do: nil

  @doc "A tag as the inspector shows it: its path's segments, the name last."
  def tag_props(%Tag{} = tag), do: %{id: tag.id, path: Tag.path(tag)}

  defp visible_tags(tree), do: tree |> Tree.all() |> Enum.filter(&Tree.visible?(tree, &1.id))

  defp descendant_ids(folders, id) do
    folders
    |> Enum.filter(&(&1.parent_id == id))
    |> Enum.flat_map(fn child -> [child.id | descendant_ids(folders, child.id)] end)
  end

  defp meta(record, zone) do
    %{
      created: stamp(record.inserted_at, zone),
      updated: stamp(record.updated_at, zone),
      resolved: stamp(Map.get(record, :resolved_at), zone)
    }
  end

  defp stamp(%DateTime{} = datetime, zone),
    do: datetime |> DateTime.shift_zone!(zone) |> Marskal.DateFormat.date_time()

  defp stamp(_datetime, _zone), do: nil

  # A To-Do task under a resolved task or project (ADR 0009).
  defp resolved_above?(user, %Task{state: :to_do} = task),
    do: MapSet.member?(Tasks.resolved_ids(user, [task.id]), task.id)

  defp resolved_above?(_user, _task), do: false

  # Flagged by its project, not by itself (ADR 0025).
  defp flagged_by_project?(%Task{flagged: false}, %Project{flagged: true}), do: true
  defp flagged_by_project?(_task, _project), do: false

  defp parent_props(_user, %Task{parent_id: nil}), do: nil

  defp parent_props(user, task) do
    case Tasks.get_task(user, task.parent_id) do
      nil -> nil
      parent -> %{id: parent.id, title: parent.title}
    end
  end

  ## Location (ADR 0017)

  defp location_value(task) do
    case Tasks.location(task) do
      id when is_atom(id) -> Atom.to_string(id)
      id -> id
    end
  end

  defp location_text(task, project) do
    case Tasks.location(task) do
      :inbox -> gettext("Inbox")
      :none -> gettext("No project")
      _id -> (project && project.title) || ""
    end
  end

  @doc """
  Where a task can move, for the location field: the inbox, no project,
  and every open project, with its own even if resolved. Loaded once as
  the field opens (`MarskalWeb.SearchChannel`); `locations/2` matches them.
  """
  def location_targets(user, %Task{} = task) do
    projects =
      user
      |> GoTo.projects()
      |> Enum.filter(&(&1.state == :to_do or &1.id == task.project_id))

    [
      %GoTo.Target{type: :view, id: :inbox, path: [gettext("Inbox")]},
      %GoTo.Target{type: :view, id: :none, path: [gettext("No project")]}
      | projects
    ]
  end

  @doc """
  The locations among `targets` that match `query`. A blank query lists
  them all in sidebar order, hidden ones last; a query matches as Go to
  does (ADR 0033).
  """
  def locations(targets, query) do
    results =
      if String.trim(query) == "",
        do: Enum.sort_by(targets, & &1.hidden),
        else: GoTo.run(targets, query)

    for target <- results do
      %{
        type: target.type,
        value: target_value(target),
        path: target.path,
        state: target.state,
        hidden: target.hidden
      }
    end
  end

  defp target_value(%GoTo.Target{type: :view, id: id}), do: Atom.to_string(id)
  defp target_value(%GoTo.Target{id: id}), do: id

  ## Tags (ADR 0005)

  @doc """
  The tags that match `query` for the tag field of `record`, leaving out
  those it has, and the visible tags a new one can be created inside.
  """
  def tag_suggestions(user, record, query) do
    tree = Tags.tree(user)
    taken = MapSet.new(direct_tag_ids(user, record, tree))

    %{
      results:
        tree
        |> Tags.search(query)
        |> Enum.reject(&MapSet.member?(taken, &1.id))
        |> Enum.map(&tag_props/1),
      parents: tree |> visible_tags() |> Enum.map(&tag_props/1)
    }
  end

  defp direct_tag_ids(user, %Task{} = task, tree) do
    [entries] = Map.values(Tags.effective_tags(user, [task], tree))
    for %{tag: tag, inherited: false} <- entries, do: tag.id
  end

  defp direct_tag_ids(user, %Project{} = project, tree),
    do: Enum.map(Tags.project_tags(user, project, tree), & &1.id)

  ## Dates (ADR 0006, ADR 0032)

  @date_fields [defer: :defer_until, planned: :planned_at, due: :due_at]

  defp dates(record, zone, inherited) do
    fields =
      for {key, field} <- @date_fields, into: %{} do
        at = Map.fetch!(record, field)

        hint =
          if field == :defer_until,
            do: DateFields.inherited_defer(record, inherited, zone),
            else: DateFields.inherited(record, inherited, field, zone)

        {key,
         %{
           text: DateFields.text(at, field, zone),
           date: at && at |> Dates.to_local(zone) |> elem(0) |> Date.to_iso8601(),
           inherited: hint
         }}
      end

    Map.merge(fields, %{
      deferred_indefinitely: record.deferred_indefinitely,
      default_times: DateFields.default_hint()
    })
  end

  @doc """
  What `text` typed in the date field `key` reads as, for the line under
  it: `%{kind: "same"}` when it is what the field shows, `"blank"`,
  `"error"`, or `"ok"` with `text` naming the day and time it would save.
  """
  def date_preview(user, record, key, text) do
    case DateFields.preview(key, text, record, user) do
      nil -> %{kind: :same}
      :blank -> %{kind: :blank}
      {:error, _text} -> %{kind: :error}
      {:ok, reads} -> %{kind: :ok, text: reads}
    end
  end

  @doc """
  A month of the calendar for the date field `key`: `month` (an ISO day in
  it), else the month of the field's day, else this month. Its weeks start
  on the user's first day.
  """
  def calendar(user, record, key, month \\ nil) do
    opened = DateFields.open_calendar(key, record, user)

    month =
      case month && Date.from_iso8601(month) do
        {:ok, date} -> Date.beginning_of_month(date)
        _ -> opened.month
      end

    first = Date.add(month, -Integer.mod(Date.day_of_week(month) - opened.week_start, 7))
    days = Enum.map(0..41, &Date.add(first, &1))

    %{
      key: key,
      month: Date.to_iso8601(month),
      label: Marskal.DateFormat.date(month, :month_year),
      today: Date.to_iso8601(opened.today),
      weekdays:
        for day <- Enum.take(days, 7) do
          %{
            short: Marskal.DateFormat.date(day, :weekday),
            long: Marskal.DateFormat.date(day, :weekday_long)
          }
        end,
      weeks:
        for week <- Enum.chunk_every(days, 7) do
          for day <- week do
            %{
              date: Date.to_iso8601(day),
              day: day.day,
              outside: day.month != month.month,
              label: Marskal.DateFormat.date(day, :long_year)
            }
          end
        end
    }
  end

  ## Review (ADR 0026)

  defp review(project, zone) do
    {count, unit} = ReviewIntervals.split(project.review_interval)

    %{
      count: count && Integer.to_string(count),
      unit: unit,
      words: project.review_interval && ReviewIntervals.words(project.review_interval),
      next:
        project.next_review_on && Marskal.DateFormat.date(project.next_review_on, :day_month_year),
      last: last_reviewed(project.last_reviewed_at, zone)
    }
  end

  defp last_reviewed(nil, _zone), do: gettext("Not reviewed yet.")

  defp last_reviewed(at, zone) do
    {date, _time} = Dates.to_local(at, zone)
    gettext("Last reviewed %{day}.", day: Marskal.DateFormat.date(date, :day_month_year))
  end
end
