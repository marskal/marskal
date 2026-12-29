defmodule Marskal.Imports.TaskpaperAdapterTest do
  use ExUnit.Case, async: true

  alias Marskal.Dates
  alias Marskal.Imports.Limits
  alias Marskal.Imports.TaskpaperAdapter

  test "an outline matches by its lines, and a zip or a Trello board does not" do
    assert TaskpaperAdapter.match?("- A task\n")
    assert TaskpaperAdapter.match?("Project:\n")
    refute TaskpaperAdapter.match?("hello")
    refute TaskpaperAdapter.match?("not an outline\n")
    refute TaskpaperAdapter.match?(<<0xFF, 0xFE>>)
    refute TaskpaperAdapter.match?(<<0x50, 0x4B, 0x03, 0x04>>)
    refute TaskpaperAdapter.match?(TrelloBoard.json())
  end

  test "a line without @id keeps its identity when another line is added" do
    ids = fn text ->
      text |> TaskpaperAdapter.parse() |> Map.fetch!(:tasks) |> Map.new(&{&1.title, &1.source_id})
    end

    before = ids.("Work:\n\t- A\n\t- B\n\t- A\n")
    later = ids.("Work:\n\t- New\n\t- A\n\t- B\n\t- A\n")

    assert Map.take(later, ["A", "B"]) == Map.take(before, ["A", "B"])
    refute later["New"] in Map.values(before)

    graph = TaskpaperAdapter.parse("Work:\n\t- A\n\t- A\n")
    assert [_, _] = graph.tasks |> Enum.map(& &1.source_id) |> Enum.uniq()
  end

  test "lines under same-titled parents are all kept" do
    graph =
      TaskpaperAdapter.parse("""
      - Trip
      \t- Day
      \t\t- Pack
      \t\t- Drive
      \t- Day
      \t\t- Pack
      \t\t- Drive
      """)

    assert Enum.map(graph.tasks, & &1.title) == ~w(Day Pack Drive Day Pack Drive)
    assert [_, _, _, _, _, _] = Enum.uniq_by(graph.tasks, & &1.source_id)

    [day, _, _, other_day, _, _] = graph.tasks

    for id <- [day.source_id, other_day.source_id] do
      under = Enum.filter(graph.tasks, &(&1.parent_source_id == id))
      assert Enum.map(under, & &1.title) == ~w(Pack Drive)
    end
  end

  test "same-titled projects, written with a colon or a dash, are all kept" do
    graph = TaskpaperAdapter.parse("Work:\n\t- Call\nWork:\n\t- Call\n- Work\n\t- Call\n")

    projects = Enum.map(graph.projects, & &1.source_id)
    assert [_, _, _] = Enum.uniq(projects)
    assert Enum.map(graph.tasks, & &1.project_source_id) == projects
  end

  test "inbox, no project, and Archive" do
    graph =
      TaskpaperAdapter.parse("""
      Inbox:
      \tKept aside
      \t- Captured
      Archive:
      \t- Old @done
      - Loose
      """)

    assert graph.source == "taskpaper"
    assert graph.folders == []
    assert [%{title: "Archive"}] = graph.projects
    assert [captured, old, loose] = graph.tasks
    assert captured.title == "Captured"
    assert captured.inbox
    refute captured.project_source_id
    assert old.title == "Old"
    assert old.state == "done"
    assert old.project_source_id == hd(graph.projects).source_id
    refute old.inbox
    assert loose.title == "Loose"
    refute loose.inbox
    refute loose.project_source_id
    assert graph.skipped_rows == 1
  end

  test "a folder by tag or by shape, and a nested project" do
    graph =
      TaskpaperAdapter.parse("""
      Bag: @folder
      \t- D
      \tKept:
      \t\t- C
      Area:
      \tOne:
      \t\t- A
      \tTwo:
      \t\t- B
      Outer:
      \t- task
      \tInner:
      \t\t- deep
      """)

    folders = Map.new(graph.folders, &{&1.name, &1})
    assert folders["Bag"]
    assert folders["Area"]
    refute Map.has_key?(folders, "Outer")

    projects = Map.new(graph.projects, &{&1.title, &1})
    assert projects["Kept"].folder_source_id == folders["Bag"].source_id
    assert projects["One"].folder_source_id == folders["Area"].source_id
    assert projects["Two"].folder_source_id == folders["Area"].source_id
    assert projects["Outer"].folder_source_id == nil

    inner = projects["Inner"]
    assert inner.folder_source_id == nil
    assert {:nested_project, "Nested project", "Outer"} in inner.problems

    tasks = Map.new(graph.tasks, &{&1.title, &1})
    assert tasks["D"].inbox
    refute tasks["D"].project_source_id
    assert tasks["C"].project_source_id == projects["Kept"].source_id
    refute tasks["C"].inbox
    assert tasks["deep"].project_source_id == inner.source_id
  end

  test "tags, dates, defer, a bad URL, and a repeat" do
    graph =
      TaskpaperAdapter.parse("""
      - Call @tags(Home : Errands, Phone) @today @priority(1)
      - Wait @defer
      - Also @defer()
      - Pay @due(2026-10-21 5pm) @planned(2026-10-21) @defer(2026-10-20 15:04)
      - Bad @url(javascript:alert\\(1\\))
      - Go @url(https://example.com/x)
      - Weekly @due(2026-10-21) @repeat-rule(FREQ=WEEKLY) @repeat-schedule-type(from-assigned) @repeat-anchor-date(dateDue)
      - Both @done @dropped(2026-10-21)
      """)

    tags = Map.new(graph.tags, &{&1.name, &1})
    assert tags["Home"].parent_source_id == nil
    assert tags["Errands"].parent_source_id == tags["Home"].source_id
    assert tags["Phone"]
    assert tags["today"]
    assert tags["priority"]

    call = task(graph, "Call")
    assert tags["Errands"].source_id in call.tag_source_ids
    assert tags["Phone"].source_id in call.tag_source_ids
    assert tags["today"].source_id in call.tag_source_ids
    assert tags["priority"].source_id in call.tag_source_ids
    refute tags["Home"].source_id in call.tag_source_ids

    assert task(graph, "Wait").deferred_indefinitely
    assert task(graph, "Also").deferred_indefinitely

    pay = task(graph, "Pay")
    assert pay.due == "2026-10-21T17:00:00"
    assert pay.planned == "2026-10-21"
    assert pay.defer_until == "2026-10-20T15:04:00"
    assert Dates.parse_source(pay.due, :due_at, "Etc/UTC")

    bad = task(graph, "Bad")
    assert bad.url == nil
    assert {:unread_value, "URL", "javascript:alert(1)"} in bad.problems

    assert task(graph, "Go").url == "https://example.com/x"

    weekly = task(graph, "Weekly")
    assert weekly.recurrence["frequency"] == "weeks"
    assert weekly.recurrence["mode"] == "regular"
    assert weekly.recurrence["anchor"] == "due"

    both = task(graph, "Both")
    assert both.state == "dropped"
    assert both.resolved_at == "2026-10-21"
  end

  test "an unreadable date is a problem and the item still comes in" do
    graph = TaskpaperAdapter.parse("- Later @due(sometime) @done(nope)\n")
    task = task(graph, "Later")
    assert task.state == "done"
    assert task.due == nil
    assert task.resolved_at == nil
    assert {:unread_value, "Due", "sometime"} in task.problems
    assert {:unread_value, "Done", "nope"} in task.problems
  end

  test "a day that does not exist is a problem, with a time or without" do
    graph =
      TaskpaperAdapter.parse("""
      - Day @due(2026-02-30)
      - Hour @due(2026-02-30 5pm)
      - Minute @due(2026-02-30 17:00)
      """)

    for task <- graph.tasks do
      assert task.due == nil
      assert [{:unread_value, "Due", "2026-02-30" <> _}] = task.problems
    end
  end

  test "the value of a tag is kept in extras" do
    graph = TaskpaperAdapter.parse("- Call @priority(1) @today @estimate(2h)\n")

    assert task(graph, "Call").extras == %{
             "estimate" => "2h",
             "tag_values" => %{"priority" => "1"}
           }

    assert Enum.map(graph.tags, & &1.name) == ["priority", "today"]
  end

  test "what a folder cannot hold is listed" do
    graph =
      TaskpaperAdapter.parse("""
      Area: @folder @due(2026-10-21) @start(2026-10-20) @flagged @context(Home) @parallel(true)
      \tA note
      \tOne:
      Plain: @folder @dropped @id(f1)
      """)

    assert [area, plain] = graph.folders
    assert area.problems == ["notes", "defer", "due", "flagged", "tags"]
    assert plain.problems == []
    assert plain.dropped
    assert graph.tags == []
  end

  test "a name inside a sentence stays in the title, and is a tag" do
    graph = TaskpaperAdapter.parse("- Talk to @Anna about it @due(2026-10-21)\n")
    task = task(graph, "Talk to @Anna about it")
    assert task.due == "2026-10-21"
    assert Enum.map(graph.tags, & &1.name) == ["Anna"]
  end

  test "a task with tasks under it, and nothing above it, is a project" do
    graph =
      TaskpaperAdapter.parse("""
      - Travel to «Destination» for «Purpose» @context(Home) @autodone
      \t«Destination» «Purpose»
      \t- Vitals
      \t\t- Medicin @context(Home)
      \t- Business cards? @context(Mac : Online)
      - Drupal security upgrade: «Name» @parallel(false)
      \t- Update the site
      - Loose
      Inbox:
      \t- Captured
      \t\t- Part
      Work:
      \t- Group
      \t\t- Step
      Area: @folder
      \t- Trip @parallel(false)
      \t\t- Pack
      \t- Errand
      """)

    projects = Map.new(graph.projects, &{&1.title, &1})

    assert MapSet.new(Map.keys(projects)) ==
             MapSet.new([
               "Travel to «Destination» for «Purpose»",
               "Drupal security upgrade: «Name»",
               "Trip",
               "Work"
             ])

    travel = projects["Travel to «Destination» for «Purpose»"]
    assert travel.notes == "«Destination» «Purpose»"
    refute travel.folder_source_id

    tasks = Map.new(graph.tasks, &{&1.title, &1})
    assert tasks["Vitals"].project_source_id == travel.source_id
    refute tasks["Vitals"].parent_source_id
    assert tasks["Medicin"].parent_source_id == tasks["Vitals"].source_id
    assert tasks["Medicin"].project_source_id == travel.source_id
    assert tasks["Business cards?"].project_source_id == travel.source_id

    assert tasks["Update the site"].project_source_id ==
             projects["Drupal security upgrade: «Name»"].source_id

    refute tasks["Loose"].project_source_id
    refute tasks["Loose"].inbox

    assert tasks["Captured"].inbox
    assert tasks["Part"].inbox
    assert tasks["Part"].parent_source_id == tasks["Captured"].source_id
    refute tasks["Captured"].project_source_id

    assert tasks["Group"].project_source_id == projects["Work"].source_id
    assert tasks["Step"].parent_source_id == tasks["Group"].source_id
    refute Enum.any?(graph.projects, &(&1.title == "Group"))

    folders = Map.new(graph.folders, &{&1.name, &1})
    assert projects["Trip"].folder_source_id == folders["Area"].source_id
    assert tasks["Pack"].project_source_id == projects["Trip"].source_id
    assert tasks["Errand"].inbox
    refute tasks["Errand"].project_source_id

    tags = Map.new(graph.tags, &{&1.name, &1})
    assert tags["Home"]
    assert tags["Mac"]
    assert tags["Online"].parent_source_id == tags["Mac"].source_id
    refute Map.has_key?(tags, "context")
    refute Map.has_key?(tags, "autodone")
    refute Map.has_key?(tags, "parallel")
    assert tags["Home"].source_id in travel.tag_source_ids
    assert tags["Home"].source_id in tasks["Medicin"].tag_source_ids
    assert tags["Online"].source_id in tasks["Business cards?"].tag_source_ids
    refute tags["Mac"].source_id in tasks["Business cards?"].tag_source_ids
  end

  test "a tag on the line goes before one in the notes" do
    graph =
      TaskpaperAdapter.parse("""
      - Pay rent @due(2026-10-21) @start(2026-10-20) @done
      \tmoved from @due(2026-09-01) and @defer(2026-08-01) by @dropped last month
      - Call
      \t@due(2026-10-22)
      """)

    pay = task(graph, "Pay rent")
    assert pay.due == "2026-10-21"
    assert pay.defer_until == "2026-10-20"
    assert pay.state == "done"
    assert task(graph, "Call").due == "2026-10-22"
  end

  test "every @tags and @context on an item counts" do
    graph =
      TaskpaperAdapter.parse("- Call @tags(Home) @tags(Phone) @context(Mac)\n\t@tags(Later)\n")

    assert Enum.map(graph.tags, & &1.name) == ~w(Home Phone Later Mac)
    assert [_, _, _, _] = task(graph, "Call").tag_source_ids
  end

  test "only the first line with an @id has it" do
    graph =
      TaskpaperAdapter.parse("""
      Work: @id(1)
      \t- Kitchen @id(1)
      \t\t- Pack
      \t- Bedroom @id(1)
      \t\t- Pack
      """)

    assert [%{source_id: "1"}] = graph.projects
    assert Enum.map(graph.tasks, & &1.title) == ~w(Kitchen Pack Bedroom Pack)
    ids = Enum.map(graph.tasks, & &1.source_id)
    assert Enum.uniq(["1" | ids]) == ["1" | ids]
    [kitchen, in_kitchen, bedroom, in_bedroom] = graph.tasks
    assert in_kitchen.parent_source_id == kitchen.source_id
    assert in_bedroom.parent_source_id == bedroom.source_id
  end

  test "an @id that reads as a tag's or a line's own id does not count" do
    graph = TaskpaperAdapter.parse("- A @id(problem) @home\n- B @id(tag:root:home)\n")
    assert ["line:" <> _, "line:" <> _] = Enum.map(graph.tasks, & &1.source_id)
  end

  test "nested projects rank after the one they were in, and an Inbox in a folder is the inbox" do
    graph =
      TaskpaperAdapter.parse("""
      A:
      B:
      C:
      \t- task
      \tInner:
      Area: @folder
      \t- Inbox
      \t\t- Buy milk
      """)

    by_rank = Enum.sort_by(graph.projects ++ graph.folders, & &1.rank)
    assert Enum.map(by_rank, &Map.get(&1, :title, Map.get(&1, :name))) == ~w(A B C Inner Area)
    assert task(graph, "Buy milk").inbox
  end

  test "a line keeps the kind of the record its id has" do
    kinds = %{"t" => :task, "p" => :project, "f" => :folder}

    graph =
      TaskpaperAdapter.parse(
        """
        Bag: @folder
        \t- Trip @id(t)
        \t\t- Pack
        - Work @id(p)
        Area: @id(f)
        \t- Loose
        """,
        kind_of: &kinds[&1]
      )

    assert Enum.map(graph.folders, & &1.name) == ~w(Bag Area)
    assert Enum.map(graph.projects, & &1.title) == ["Work"]
    assert Enum.map(graph.tasks, & &1.title) == ~w(Trip Pack Loose)
    assert Enum.all?(graph.tasks, & &1.inbox)
    assert task(graph, "Pack").parent_source_id == "t"
  end

  test "refuses an outline over the record limit" do
    assert_raise ArgumentError, "This outline has too many items.", fn ->
      TaskpaperAdapter.parse("- A\n- B\n", limits: %Limits{records: 1})
    end
  end

  test "a file that is not an outline is refused with a message for the user" do
    assert_raise ArgumentError, ~r/not a TaskPaper outline/, fn ->
      TaskpaperAdapter.parse("just words\n")
    end

    assert_raise ArgumentError, "This file is not UTF-8 text.", fn ->
      TaskpaperAdapter.parse(<<0xFF, 0xFE>>)
    end
  end

  test "a word joiner before an @ is dropped" do
    graph = TaskpaperAdapter.parse("- Email \u2060@Anna\n")
    assert [%{title: "Email @Anna"}] = graph.tasks
    assert graph.tags == []
  end

  defp task(graph, title), do: Enum.find(graph.tasks, &(&1.title == title))
end
