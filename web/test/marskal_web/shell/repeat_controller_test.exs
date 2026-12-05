defmodule MarskalWeb.Shell.RepeatControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Marskal.AccountsFixtures

  alias Marskal.Dates
  alias Marskal.Projects
  alias Marskal.Recurrence
  alias Marskal.Recurrence.Series
  alias Marskal.Tasks
  alias MarskalWeb.Shell.RepeatDraft
  alias MarskalWeb.Shell.RepeatProps

  @zone "Europe/Copenhagen"
  # Friday 9 October, 17:00 in Copenhagen.
  @friday ~U[2026-10-09 15:00:00Z]

  setup %{conn: conn} do
    user = user_fixture()

    conn =
      conn |> log_in_user(user) |> put_req_header("accept", "application/json")

    %{conn: conn, user: user}
  end

  describe "RepeatProps.build/3" do
    test "a task that does not repeat, one that does, and one whose series was deleted", %{
      user: user
    } do
      task = task_fixture(user, %{due_at: @friday})

      assert %{status: "none", kind: "task", title: "Trash"} =
               RepeatProps.build(user, :task, task)

      rule = %{mode: :regular, anchor: :due, interval: 1, frequency: :weeks, weekdays: [2, 5]}
      {:ok, series} = Recurrence.repeat_task(user, task.id, rule, command())
      {:ok, _} = Tasks.complete_task(user, task.id, command())
      [next] = Enum.reject(Tasks.list_open(user), &(&1.id == task.id))

      assert %{
               status: "repeating",
               paused: false,
               summary: "Repeats weekly on Tue and Fri",
               upcoming: [_, _, _],
               previous_id: previous
             } = RepeatProps.build(user, "task", next)

      assert previous == task.id

      {:ok, _} = Recurrence.delete_series(user, series.id, command())
      assert %{status: "deleted"} = RepeatProps.build(user, :task, Tasks.get_task(user, next.id))
    end

    test "a project's line, paused", %{user: user} do
      {:ok, project} =
        Projects.create_project(user, %{title: "Review", due_at: @friday}, command())

      rule = %{mode: :on_completion, anchor: :due, interval: 3, frequency: :days}
      {:ok, series} = Recurrence.repeat_project(user, project.id, rule, command())
      {:ok, _} = Recurrence.stop_series(user, series.id, command())

      assert %{
               status: "repeating",
               kind: "project",
               paused: true,
               summary: "Repeats 3 days after completion",
               previous_id: nil
             } = RepeatProps.build(user, :project, Projects.get_project(user, project.id))
    end
  end

  describe "draft" do
    test "opens a new weekly rule on the task's weekday, and takes a row and a kind", %{
      conn: conn,
      user: user
    } do
      task = task_fixture(user, %{due_at: @friday})

      dialog = post_draft(conn, task, %{})

      assert %{
               "draft" => %{"repeat" => "weekly", "weekdays" => [5], "next" => "2026-10-09"},
               "running" => false,
               "week" => [_, _, _, _, _, _, _],
               "preview" => [_ | _],
               "ordinals" => %{"day" => day_ordinals, "work_day" => work_day_ordinals}
             } = dialog

      assert Enum.count(day_ordinals) == 31 + 5
      assert Enum.count(work_day_ordinals) == 23 + 5
      assert %{"value" => -2, "label" => "2nd to last"} in day_ordinals

      added =
        post_draft(conn, task, %{draft: dialog["draft"], params: %{}, op: "add_row", index: 0})

      assert added["draft"]["weekdays"] == [5, 6]

      # A new kind of repeat starts over with the days of Next.
      monthly =
        post_draft(conn, task, %{draft: added["draft"], params: %{repeat: "monthly"}})

      assert %{"repeat" => "monthly", "rows" => [%{"ordinal" => 9, "kind" => "day"}]} =
               monthly["draft"]

      # An ordinal its kind of day cannot take becomes the first.
      changed =
        post_draft(conn, task, %{
          draft: monthly["draft"],
          params: %{rows: %{"0" => %{ordinal: "9", kind: "friday"}}}
        })

      assert [%{"ordinal" => 1, "kind" => "friday"}] = changed["draft"]["rows"]
    end

    test "Next and the rule give the dates after it", %{conn: conn, user: user} do
      year = Dates.today(@zone).year + 1
      task = task_fixture(user, %{})
      dialog = post_draft(conn, task, %{})

      answer =
        post_draft(conn, task, %{
          draft: dialog["draft"],
          params: %{repeat: "daily", next: "#{year}-03-02", anchor: "planned"}
        })

      assert answer["preview"] == [
               "2 Mar #{year}",
               "3 Mar #{year}",
               "4 Mar #{year}",
               "5 Mar #{year}"
             ]
    end
  end

  describe "save" do
    test "makes the task repeat, from Next, and answers with the inspector", %{
      conn: conn,
      user: user
    } do
      task = task_fixture(user, %{due_at: @friday})
      dialog = post_draft(conn, task, %{})

      conn =
        post(conn, ~p"/next/shell/repeat/task/#{task.id}", %{
          draft: dialog["draft"],
          params: %{weekdays: %{"0" => "2"}}
        })

      assert %{"inspector" => _} = json_response(conn, 200)

      %{series_id: series_id, occurrence_for: @friday} = Tasks.get_task(user, task.id)

      assert %Series{mode: :regular, frequency: :weeks, weekdays: [2]} =
               Recurrence.get_series(user, series_id)
    end

    test "edits a project's running rule", %{conn: conn, user: user} do
      {:ok, project} =
        Projects.create_project(user, %{title: "Review", due_at: @friday}, command())

      rule = %{mode: :regular, anchor: :due, interval: 1, frequency: :days}
      {:ok, series} = Recurrence.repeat_project(user, project.id, rule, command())
      project = Projects.get_project(user, project.id)

      dialog = post_draft(conn, project, %{})
      assert %{"running" => true, "draft" => %{"repeat" => "daily"}} = dialog

      conn =
        post(conn, ~p"/next/shell/repeat/project/#{project.id}", %{
          draft: dialog["draft"],
          params: %{interval: "2"}
        })

      assert %{"inspector" => _} = json_response(conn, 200)
      assert Recurrence.get_series(user, series.id).interval == 2
    end

    test "says what is wrong, and changes nothing", %{conn: conn, user: user} do
      task = task_fixture(user, %{due_at: @friday})
      dialog = post_draft(conn, task, %{})

      conn =
        post(conn, ~p"/next/shell/repeat/task/#{task.id}", %{
          draft: dialog["draft"],
          params: %{interval: "0"}
        })

      assert %{"errors" => %{"repeat" => "Every must be greater than 0."}} =
               json_response(conn, 422)

      assert Tasks.get_task(user, task.id).series_id == nil
    end
  end

  test "pauses, resumes, and stops a series; History shows its occurrences", %{
    conn: conn,
    user: user
  } do
    task = task_fixture(user, %{due_at: @friday})
    rule = %{mode: :regular, anchor: :due, interval: 1, frequency: :days}
    {:ok, series} = Recurrence.repeat_task(user, task.id, rule, command())
    {:ok, _} = Tasks.complete_task(user, task.id, command())
    [next] = Enum.reject(Tasks.list_open(user), &(&1.id == task.id))

    conn = get(conn, ~p"/next/shell/repeat/task/#{next.id}/history")

    assert %{
             "repeat_history" => %{
               "title" => "Trash",
               "streak" => 1,
               "done" => 1,
               "entries" => entries
             }
           } = json_response(conn, 200)

    assert %{"type" => "occurrence", "state" => "done", "id" => done_id} =
             Enum.find(entries, &(&1["state"] == "done"))

    assert done_id == task.id
    assert Enum.any?(entries, &(&1["type"] == "missed"))

    conn = post(recycle(conn), ~p"/next/shell/repeat/task/#{next.id}/pause")
    assert %{"inspector" => _} = json_response(conn, 200)
    assert Recurrence.get_series(user, series.id).stopped_at

    conn = post(recycle(conn), ~p"/next/shell/repeat/task/#{next.id}/resume")
    assert %{"inspector" => _} = json_response(conn, 200)
    assert Recurrence.get_series(user, series.id).stopped_at == nil

    conn = delete(recycle(conn), ~p"/next/shell/repeat/task/#{next.id}")
    assert %{"inspector" => _} = json_response(conn, 200)
    assert Recurrence.get_series(user, series.id) == nil
    assert Tasks.get_task(user, next.id).series_id == series.id
  end

  test "another user's task or project is refused, and left as it was", %{conn: conn} do
    other = user_fixture()
    task = task_fixture(other, %{due_at: @friday})

    {:ok, project} =
      Projects.create_project(other, %{title: "Theirs", due_at: @friday}, command())

    rule = %{mode: :regular, anchor: :due, interval: 1, frequency: :days}
    {:ok, series} = Recurrence.repeat_project(other, project.id, rule, command())

    assert %{"errors" => %{"repeat" => "That task is not available."}} =
             conn |> post(~p"/next/shell/repeat/task/#{task.id}/draft", %{}) |> json_response(404)

    draft = %{repeat: "daily", interval: 1, anchor: "due", weekdays: [5], rows: []}

    assert conn
           |> post(~p"/next/shell/repeat/task/#{task.id}", %{draft: draft})
           |> json_response(404)

    assert Tasks.get_task(other, task.id).series_id == nil

    for path <- [
          ~p"/next/shell/repeat/project/#{project.id}/pause",
          ~p"/next/shell/repeat/project/#{project.id}"
        ] do
      assert conn |> post(path, %{draft: draft}) |> json_response(404)
    end

    assert conn |> delete(~p"/next/shell/repeat/project/#{project.id}") |> json_response(404)
    assert conn |> get(~p"/next/shell/repeat/project/#{project.id}/history") |> json_response(404)

    assert %Series{stopped_at: nil, interval: 1} = Recurrence.get_series(other, series.id)
  end

  test "a kind that is not a task or project is not found", %{conn: conn} do
    assert conn
           |> post(~p"/next/shell/repeat/folder/#{Ecto.UUID.generate(version: 7)}/draft", %{})
           |> json_response(404)
  end

  test "from_json/2 reads the client's draft strictly" do
    draft =
      RepeatDraft.from_json(
        %{
          "repeat" => "yearly",
          "interval" => "2",
          "anchor" => "nonsense",
          "weekdays" => [9],
          "rows" => [%{"month" => 13, "ordinal" => 40, "kind" => "day"}]
        },
        ~D[2026-10-09]
      )

    # No weekday it can take: the days start over from the date.
    assert %{repeat: :yearly, interval: "2", anchor: :due, weekdays: [5], rows: [{10, 9, :day}]} =
             draft

    # A month it cannot be is January, an ordinal it cannot take the first.
    assert %{rows: [{1, 1, :day}]} =
             RepeatDraft.from_json(
               %{
                 "repeat" => "yearly",
                 "weekdays" => [1],
                 "rows" => [%{"month" => 13, "ordinal" => 40, "kind" => "day"}]
               },
               ~D[2026-10-09]
             )
  end

  defp post_draft(conn, record, body) do
    kind = if match?(%Projects.Project{}, record), do: "project", else: "task"

    conn
    |> post(~p"/next/shell/repeat/#{kind}/#{record.id}/draft", body)
    |> json_response(200)
    |> Map.fetch!("repeat_dialog")
  end

  defp task_fixture(user, attrs) do
    {:ok, task} =
      Tasks.create_task(user, Map.merge(%{title: "Trash", inbox: false}, attrs), command())

    task
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
