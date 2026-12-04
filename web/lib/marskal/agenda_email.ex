defmodule Marskal.AgendaEmail do
  @moduledoc """
  Who gets the daily agenda email, and what it holds (ADR 0042).

  A user who turned it on gets it once a day, once their clock passes the
  time they chose. It holds today's agenda as the Agenda view shows it:
  what is due, overdue too, and what is planned, earlier plans still to do
  included. A day with none of those sends nothing. The email itself is
  `MarskalWeb.AgendaEmail`, since its text is translated (ADR 0028).
  """

  import Ecto.Query

  alias Marskal.Accounts.User
  alias Marskal.Accounts.UserPreferences
  alias Marskal.Repo
  alias Marskal.Tasks
  alias Marskal.Tasks.EffectiveDates

  @doc """
  Each confirmed user with the email on whose clock is past their send
  time at `now`, with the day it is for them: `[{user, date}]`. The user
  has its preferences loaded.
  """
  def recipients(%DateTime{} = now \\ DateTime.utc_now()) do
    from(u in User,
      join: p in UserPreferences,
      on: p.user_id == u.id,
      where: p.agenda_email and not is_nil(u.confirmed_at),
      where:
        fragment(
          "((? AT TIME ZONE 'UTC') AT TIME ZONE ?)::time",
          type(^now, :utc_datetime),
          p.timezone
        ) >=
          p.agenda_email_at,
      select: %{u | preferences: p}
    )
    |> Repo.all()
    |> Enum.map(&{&1, now |> DateTime.shift_zone!(&1.preferences.timezone) |> DateTime.to_date()})
  end

  @doc """
  The agenda for `date`, as the email lists it: `%{due: entries, planned:
  entries}`, each entry `%{task:, due_at:, planned_at:}` with the dates the
  task goes by, its own or inherited, and the task's project loaded. Only
  tasks still to do; a task both due and planned is under due.
  """
  def agenda(%User{} = user, %Date{} = date) do
    due = user |> Tasks.list_due(date, overdue: true) |> to_do()
    due_ids = MapSet.new(due, & &1.id)

    planned =
      user
      |> Tasks.list_planned(date, carry_over: true)
      |> to_do()
      |> Enum.reject(&MapSet.member?(due_ids, &1.id))

    dates = EffectiveDates.for_tasks(user, due ++ planned)
    entries = &Enum.map(Repo.preload(&1, :project), fn task -> entry(task, dates) end)

    %{due: entries.(due), planned: entries.(planned)}
  end

  @doc "Whether an agenda has nothing to send."
  def empty?(%{due: [], planned: []}), do: true
  def empty?(_agenda), do: false

  defp to_do(tasks), do: Enum.filter(tasks, &(&1.state == :to_do))

  defp entry(task, dates) do
    effective = Map.get(dates, task.id, %{})

    %{
      task: task,
      due_at: Map.get(effective, :due_at) || task.due_at,
      planned_at: Map.get(effective, :planned_at) || task.planned_at
    }
  end
end
