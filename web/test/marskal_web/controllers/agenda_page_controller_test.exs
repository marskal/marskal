defmodule MarskalWeb.AgendaPageControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Inertia.Testing
  import Marskal.AccountsFixtures

  alias Marskal.Tasks

  setup %{conn: conn} do
    user = user_fixture()
    today = Marskal.Dates.today(Marskal.Accounts.timezone(user))
    %{conn: log_in_user(conn, user), user: user, today: today}
  end

  test "today: due and overdue, then planned; a task both due and planned shows once, under Due",
       %{conn: conn, user: user, today: today} do
    {:ok, overdue} = task(user, "Overdue", due_at: at(Date.add(today, -2)))
    {:ok, both} = task(user, "Both", due_at: at(today), planned_at: at(today))
    {:ok, planned} = task(user, "Planned", planned_at: at(today))
    {:ok, _later} = task(user, "Later", planned_at: at(Date.add(today, 3)))

    conn = get(conn, ~p"/next/agenda")

    assert inertia_component(conn) == "Agenda"
    props = inertia_props(conn)
    assert props.current == %{nav: "agenda"}
    assert props.day.offset == 0
    assert props.day.date == Date.to_iso8601(today)

    groups = Map.new(props.tasks, &{&1.id, &1.group})
    assert groups == %{overdue.id => "due", both.id => "due", planned.id => "planned"}
  end

  test "another day: only its own, without what is overdue", %{
    conn: conn,
    user: user,
    today: today
  } do
    day = Date.add(today, 3)
    {:ok, _overdue} = task(user, "Overdue", due_at: at(Date.add(today, -2)))
    {:ok, later} = task(user, "Later", planned_at: at(day))

    conn = get(conn, ~p"/next/agenda?date=#{Date.to_iso8601(day)}")
    props = inertia_props(conn)

    assert props.day.offset == 3
    assert props.day.previous == Date.to_iso8601(Date.add(day, -1))
    assert [%{id: id, group: "planned"}] = props.tasks
    assert id == later.id
  end

  test "a date that does not read is today", %{conn: conn} do
    assert inertia_props(get(conn, ~p"/next/agenda?date=nope")).day.offset == 0
  end

  test "completes a task, answered with that day's rows", %{
    conn: conn,
    user: user,
    today: today
  } do
    day = Date.add(today, 1)
    {:ok, a} = task(user, "A", due_at: at(day))
    {:ok, b} = task(user, "B", planned_at: at(day))
    b_id = b.id

    conn =
      post(conn, ~p"/next/agenda/#{Date.to_iso8601(day)}/tasks/#{a.id}/state", %{state: "done"})

    assert %{"tasks" => [%{"id" => ^b_id, "group" => "planned"}]} = json_response(conn, 200)
    assert Tasks.get_task(user, a.id).state == :done
  end

  test "another user's tasks are not listed, and cannot be changed", %{
    conn: conn,
    today: today
  } do
    other = user_fixture()
    {:ok, theirs} = task(other, "Theirs", due_at: at(today))

    assert inertia_props(get(conn, ~p"/next/agenda")).tasks == []

    conn =
      post(conn, ~p"/next/agenda/#{Date.to_iso8601(today)}/tasks/#{theirs.id}/state", %{
        state: "done"
      })

    assert %{"errors" => _} = json_response(conn, 422)
    assert Tasks.get_task(other, theirs.id).state == :to_do
  end

  defp task(user, title, dates) do
    attrs = dates |> Map.new(fn {k, v} -> {Atom.to_string(k), v} end) |> Map.put("title", title)
    Tasks.create_task(user, Map.put(attrs, "inbox", false), command())
  end

  # Noon on `date`, in the user's zone (the default).
  defp at(date) do
    date |> DateTime.new!(~T[12:00:00], "Europe/Copenhagen") |> DateTime.shift_zone!("Etc/UTC")
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
