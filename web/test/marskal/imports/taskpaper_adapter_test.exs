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

  test "refuses an outline over the record limit" do
    assert_raise ArgumentError, "This outline has too many items.", fn ->
      TaskpaperAdapter.parse("- A\n- B\n", limits: %Limits{records: 1})
    end
  end

  defp task(graph, title), do: Enum.find(graph.tasks, &(&1.title == title))
end
