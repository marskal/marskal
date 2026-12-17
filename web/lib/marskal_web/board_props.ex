defmodule MarskalWeb.BoardProps do
  @moduledoc """
  What a project's board (ADR 0041) and a tag's (ADR 0044) share on the
  server: the Done column's rows.
  """

  @done_days 7

  @doc """
  The Done column: the Done cards among `cards`, newest first, each
  followed by its subtasks from `tasks`. Unless Done is in `show`, only
  those done in the last 7 days of the user's calendar.
  """
  def done(user, cards, tasks, show) do
    since = if :done in show, do: nil, else: done_since(user)

    roots =
      cards
      |> Enum.filter(&(&1.state == :done and (is_nil(since) or done_since?(&1, since))))
      |> Enum.sort_by(&{DateTime.to_unix(resolved_at(&1), :microsecond), &1.id}, :desc)

    MarskalWeb.TaskProps.rows(user, roots ++ below(tasks, roots), :nested)
  end

  defp resolved_at(task), do: task.resolved_at || task.updated_at

  defp done_since(user) do
    zone = Marskal.Accounts.timezone(user)
    day = Date.add(Marskal.Dates.today(zone), 1 - @done_days)
    {since, _until} = Marskal.Dates.day_bounds(day, zone)
    since
  end

  defp done_since?(task, since), do: DateTime.compare(resolved_at(task), since) != :lt

  # Every task below `roots`, each subtree in a row.
  defp below(tasks, roots) do
    children = Enum.group_by(tasks, & &1.parent_id)
    Enum.flat_map(roots, &descendants(children, &1.id))
  end

  defp descendants(children, id),
    do: Enum.flat_map(Map.get(children, id, []), &[&1 | descendants(children, &1.id)])
end
