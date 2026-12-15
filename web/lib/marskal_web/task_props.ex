defmodule MarskalWeb.TaskProps do
  @moduledoc """
  The rows of an Inertia task list (`assets/svelte/components/tasks/`), as
  plain maps: what a row shows beside its title, derived here (ADR 0005,
  0006, 0007, 0025), with dates formatted in the user's zone and locale
  (ADR 0027).

  `rows/3` takes the tasks a page lists and an order:

  - `:flat` keeps the given order; a subtask names its parent, for the
    breadcrumb.
  - `:outline` puts each subtask under its parent, siblings by rank. A
    task whose parent is not listed starts at the top (ADR 0009).
  - `:nested` is an outline whose top level keeps the given order.

  The client works out depth and collapse from `parent_id` and the order,
  so a move it shows before the server answers needs no server render.
  """

  alias Marskal.Dates
  alias Marskal.Tags.Tag
  alias MarskalWeb.DateFields

  @doc "The rows for `tasks`, in `order`."
  def rows(user, tasks, order \\ :flat) when order in [:flat, :outline, :nested] do
    tasks = order(tasks, order)
    notes = MarskalWeb.TaskList.annotate(user, tasks)
    zone = Marskal.Accounts.timezone(user)
    now = DateTime.utc_now()
    today = Dates.today(zone)
    context = %{notes: notes, zone: zone, now: now, today: today}

    Enum.map(tasks, &row(&1, context))
  end

  @doc "`tasks` in list order: as given, or outline order (see the moduledoc)."
  def order(tasks, :flat), do: tasks

  def order(tasks, order) do
    ids = MapSet.new(tasks, & &1.id)

    children =
      Enum.group_by(tasks, fn task ->
        if MapSet.member?(ids, task.parent_id), do: task.parent_id, else: :top
      end)

    walk(children, :top, order == :nested)
  end

  defp walk(children, key, as_given?) do
    children
    |> Map.get(key, [])
    |> then(fn tasks ->
      if key == :top and as_given?, do: tasks, else: Enum.sort_by(tasks, &{&1.rank, &1.id})
    end)
    |> Enum.flat_map(&[&1 | walk(children, &1.id, as_given?)])
  end

  defp row(task, %{notes: notes} = context) do
    dates = Map.get(notes.dates, task.id, task)
    parent = notes.parents[task.id]

    %{
      id: task.id,
      title: task.title,
      state: task.state,
      parent_id: task.parent_id,
      crumb: parent && parent.title,
      inbox: task.inbox,
      project_id: task.project_id,
      section_id: task.section_id,
      url: task.url,
      url_safe: Marskal.Url.safe?(task.url),
      notes_html: notes_html(task.notes),
      own_flag: task.flagged,
      flagged: MapSet.member?(notes.flagged, task.id),
      repeating: MapSet.member?(notes.repeating, task.id),
      unavailable: MapSet.member?(notes.unavailable, task.id),
      resolved_above: MapSet.member?(notes.resolved, task.id),
      tags:
        for %{tag: tag, inherited: inherited} <- Map.get(notes.tags, task.id, []) do
          %{id: tag.id, path: Tag.path(tag), state: tag.state, inherited: inherited}
        end,
      deferred: deferred(notes, task, dates, context),
      planned: planned(task, dates, context),
      due: due(task, dates, context)
    }
  end

  defp notes_html(notes) when is_binary(notes) and notes != "", do: Marskal.Notes.html(notes)
  defp notes_html(_notes), do: nil

  # Defer comes from the task or anything above it; the latest one wins.
  # `until` is set when it ends at a time, rather than indefinitely.
  defp deferred(notes, task, dates, %{zone: zone, today: today, now: now}) do
    if MapSet.member?(notes.deferred, task.id) do
      until? = Dates.deferred?(dates, now) and not dates.deferred_indefinitely

      %{until: if(until?, do: DateFields.short(dates.defer_until, :defer_until, zone, today))}
    end
  end

  defp planned(task, %{planned_at: %DateTime{} = at}, %{zone: zone, today: today}) do
    %{
      text: DateFields.short(at, :planned_at, zone, today),
      today: task.state == :to_do and elem(Dates.to_local(at, zone), 0) == today,
      inherited: is_nil(task.planned_at)
    }
  end

  defp planned(_task, _dates, _context), do: nil

  defp due(task, %{due_at: %DateTime{} = at}, %{zone: zone, today: today, now: now}) do
    %{
      text: DateFields.short(at, :due_at, zone, today),
      overdue: Dates.overdue?(%{state: task.state, due_at: at}, now),
      inherited: is_nil(task.due_at)
    }
  end

  defp due(_task, _dates, _context), do: nil
end
