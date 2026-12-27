defmodule Marskal.Imports.TaskpaperTest do
  use ExUnit.Case, async: true

  alias Marskal.Imports.Taskpaper

  test "parses projects, tasks, notes, tags, and indents" do
    {items, skipped} =
      Taskpaper.parse("""
      Work: @flagged
      \t- Buy milk @errand @due(2026-10-21)
      \t\tThe note
      \t\t
      \t\tSecond line
      \t- email me@work.com
      \t    - Four spaces
      """)

    assert skipped == 0
    assert [work] = items
    assert work.type == :project
    assert work.text == "Work"
    assert work.tags == [{"flagged", nil}]

    assert [buy, email] = work.children
    assert buy.text == "Buy milk"
    assert buy.tags == [{"errand", nil}, {"due", "2026-10-21"}]
    assert buy.notes == "The note\n\nSecond line"
    assert email.text == "email me@work.com"
    assert email.tags == []
    assert [%{text: "Four spaces"}] = email.children
    assert work.notes == ""
  end

  test "keeps a colon in a project name and tags only after it" do
    {[project], 0} = Taskpaper.parse("Name: more: @done(2026-10-21)\n")
    assert project.text == "Name: more"
    assert project.tags == [{"done", "2026-10-21"}]

    {[project], 0} = Taskpaper.parse("Project @flagged:\n\t- Task\n")
    assert project.text == "Project @flagged"
    assert project.tags == []
    assert [%{text: "Task"}] = project.children
  end

  test "stores tag values raw and ignores an unclosed parenthesis" do
    {[task], 0} = Taskpaper.parse("- Call @tags(Errands\\, Phone) @due(nope\n")
    assert task.tags == [{"tags", "Errands\\, Phone"}]
    assert task.text == "Call @tags(Errands\\, Phone) @due(nope"
  end

  test "a tag at the end leaves the text, and one inside a sentence stays" do
    {[task], 0} = Taskpaper.parse("- Talk to @Anna about it @due(2026-10-21) @flagged \n")
    assert task.text == "Talk to @Anna about it"
    assert task.tags == [{"Anna", nil}, {"due", "2026-10-21"}, {"flagged", nil}]

    {[task], 0} = Taskpaper.parse("- Call\n\tAsk @Bob first\n\tthen @home\n\t@due(2026-10-21)\n")
    assert task.notes == "Ask @Bob first\nthen"
    assert task.tags == []
    assert task.note_tags == [{"Bob", nil}, {"home", nil}, {"due", "2026-10-21"}]
  end

  test "blank lines go with the note after them, also past a child" do
    {[work], 0} = Taskpaper.parse("Work:\n\t- A\n\n\tFirst\n\n\n\tSecond\n\n\t- B\n\tThird\n")
    assert work.notes == "First\n\n\nSecond\n\nThird"
    assert Enum.map(work.children, & &1.notes) == ["", ""]

    {[work], 0} = Taskpaper.parse("\n\nWork:\n\tFirst\n\n\t- A\n\tSecond\n\n")
    assert work.notes == "First\n\nSecond"
  end

  test "a tag ends at a space or the end of the line" do
    {[task], 0} = Taskpaper.parse("- Is it @done, or (see @bob) not?\n")
    assert task.text == "Is it @done, or (see @bob) not?"
    assert task.tags == []

    {[task], 0} = Taskpaper.parse("- Read @url(https://example.com/A_(b))\n")
    assert task.text == "Read @url(https://example.com/A_(b))"
    assert task.tags == []

    {[task], 0} = Taskpaper.parse("- Read @url(https://example.com/A_\\(b\\)) @c(d)\n")
    assert task.text == "Read"
    assert task.tags == [{"url", "https://example.com/A_\\(b\\)"}, {"c", "d"}]

    {[task], 0} = Taskpaper.parse("- hello @a(b @c(d)\n")
    assert task.text == "hello @a(b"
    assert task.tags == [{"c", "d"}]
  end

  test "a tag name is letters, digits, some punctuation, and emoji" do
    {[task], 0} = Taskpaper.parse("- Go @x-y.z_2 @Købmand @🏠\n")
    assert task.text == "Go"
    assert Enum.map(task.tags, &elem(&1, 0)) == ["x-y.z_2", "Købmand", "🏠"]

    for text <- ["Go @home!", "Go @a/b", "Go @done…", "Go @Anna: now"] do
      assert {[%{text: ^text, tags: []}], 0} = Taskpaper.parse("- #{text}\n")
    end
  end

  test "a word joiner keeps an @ from being a tag, and is dropped" do
    {[task, project], 0} =
      Taskpaper.parse("- Email \u2060@Anna\n\t\u2060@bob first\nPlan \u2060@home:\n")

    assert task.text == "Email @Anna"
    assert task.notes == "@bob first"
    assert task.tags == []
    assert project.text == "Plan @home"
    assert project.tags == []
  end

  test "a task may start with an asterisk or a plus" do
    {[one, two, three], 0} = Taskpaper.parse("* One\n+ Two\n- Three\n")

    assert Enum.map([one, two, three], &{&1.type, &1.text}) == [
             task: "One",
             task: "Two",
             task: "Three"
           ]

    assert_raise ArgumentError, fn -> Taskpaper.parse("*One*\n+45 12 34\n") end
  end

  test "any steady indent nests" do
    for indent <- ["\t", "  ", "   ", "    "] do
      text =
        Enum.map_join(
          [{0, "Groceries:"}, {1, "- Milk"}, {2, "- Oat"}, {2, "The blue one"}, {1, "- Eggs"}],
          "\n",
          fn {level, line} -> String.duplicate(indent, level) <> line end
        )

      assert {[%{text: "Groceries", children: [milk, eggs]}], 0} = Taskpaper.parse(text)
      assert %{text: "Milk", notes: "The blue one", children: [%{text: "Oat"}]} = milk
      assert %{text: "Eggs", children: []} = eggs
    end
  end

  test "a note goes to the nearest line above it that is indented less" do
    {[a, b], 1} =
      Taskpaper.parse("""
      - A
      \t- A1
      \t\t- A2
      \tfor A
      \t\tfor A1
      - B
      \tfor B
      for none
      """)

    assert a.notes == "for A"
    assert [%{notes: "for A1", children: [%{notes: ""}]}] = a.children
    assert b.notes == "for B"
  end

  test "an outline over the limit is refused as it is read" do
    assert {[_, _], 0} = Taskpaper.parse("- A\n- B\n", 2)

    assert_raise ArgumentError, "This outline has too many items.", fn ->
      Taskpaper.parse("- A\n- B\n- C\n", 2)
    end
  end

  test "a leading backslash keeps a note that would be a task or a project" do
    {[task], 0} =
      Taskpaper.parse("""
      - Task
      \t\\- looks like a task
      \t\\Project:
      \tKeep this
      """)

    assert task.notes == "- looks like a task\nProject:\nKeep this"
  end

  test "an orphan note is counted and a file with neither task nor project is refused" do
    {items, skipped} = Taskpaper.parse("- Task\nLeft out\n")
    assert [%{text: "Task"}] = items
    assert skipped == 1

    assert_raise ArgumentError, ~r/not a TaskPaper outline/, fn ->
      Taskpaper.parse("just words\n")
    end

    assert_raise ArgumentError, "This file is not UTF-8 text.", fn ->
      Taskpaper.parse(<<0xFF, 0xFE>>)
    end
  end

  test "accepts a BOM and CRLF" do
    text = "\uFEFFWork:\r\n\t- Task\r\n\t\tnote\r\n"
    {[work], 0} = Taskpaper.parse(text)
    assert work.text == "Work"
    assert [%{text: "Task", notes: "note"}] = work.children

    assert Taskpaper.outline?("- A task\n")
    assert Taskpaper.outline?(text)
    refute Taskpaper.outline?("hello\n")
    refute Taskpaper.outline?(<<0xFF>>)
  end
end
