defmodule Marskal.ViewsTest do
  use Marskal.DataCase, async: true

  alias Marskal.AccountsFixtures
  alias Marskal.Changes.Change
  alias Marskal.Projects
  alias Marskal.Recurrence
  alias Marskal.Repo
  alias Marskal.Sync
  alias Marskal.Sync.Push
  alias Marskal.Tags
  alias Marskal.Tags.Tag
  alias Marskal.Tasks
  alias Marskal.Views
  alias Marskal.Views.Placement
  alias Marskal.Views.Rule
  alias Marskal.Views.Section
  alias Marskal.Views.View

  setup do
    user = AccountsFixtures.user_fixture()
    person = tag(user, "Person")
    %{user: user, person: person}
  end

  describe "rules" do
    test "a tag rule parses, with its id lowercased" do
      id = uuid()
      assert {:ok, %{"tag" => ^id}} = Rule.parse(%{"tag" => String.upcase(id)})
    end

    test "an unknown operator is not guessed at" do
      assert {:error, :unknown_operator} = Rule.parse(%{"due_before" => "+7d"})
    end

    test "malformed rules are invalid" do
      for rule <- [%{}, %{"tag" => "nope"}, %{"tag" => 1}, %{"tag" => uuid(), "x" => 1}, []] do
        assert {:error, :invalid_rule} = Rule.parse(rule), inspect(rule)
      end
    end

    test "a rule past 4 KiB is too large" do
      assert {:error, :rule_too_large} = Rule.parse(%{"tag" => String.duplicate("a", 5000)})
    end
  end

  describe "views" do
    test "a view's rule names the user's own tags", %{user: user, person: person} do
      other = AccountsFixtures.user_fixture()

      assert {:error, changeset} =
               Views.create_view(other, %{rule: %{"tag" => person.id}}, uuid())

      assert "must name your own tags" in errors_on(changeset).rule

      assert {:error, changeset} = Views.create_view(user, %{rule: %{"soon" => true}}, uuid())
      assert "uses an operator this version does not know" in errors_on(changeset).rule

      assert {:ok, %View{layout: "list", rank: rank}} =
               Views.create_view(user, %{name: "People", rule: %{"tag" => person.id}}, uuid())

      assert rank
    end

    test "matches the tag's subtree, through the project too", %{user: user, person: person} do
      wife = tag(user, "Wife", person)
      other = tag(user, "Errands")
      {:ok, project} = Projects.create_project(user, %{title: "Family"}, uuid())
      {:ok, _} = Tags.tag_project(user, project.id, wife.id, uuid())

      own = tagged_task(user, "Call", person)
      child = tagged_task(user, "Flowers", wife)

      {:ok, in_project} =
        Tasks.create_task(user, %{title: "Plan", project_id: project.id}, uuid())

      _elsewhere = tagged_task(user, "Milk", other)

      {:ok, view} = Views.create_view(user, %{rule: %{"tag" => person.id}}, uuid())

      assert ids(Repo.all(Views.matching_query(user, view))) ==
               ids([own, child, in_project])
    end

    test "a merged tag stands for the one it went into, a deleted one for nothing",
         %{user: user, person: person} do
      dup = tag(user, "People")
      task = tagged_task(user, "Call", person)
      {:ok, view} = Views.create_view(user, %{rule: %{"tag" => dup.id}}, uuid())

      {:ok, _} = Tags.merge_tag(user, dup.id, person.id, uuid())
      assert ids(Repo.all(Views.matching_query(user, view))) == [task.id]

      {:ok, _} = Tags.delete_tag(user, person.id, uuid())
      assert Repo.all(Views.matching_query(user, view)) == []
    end
  end

  describe "a tag's board" do
    test "the first switch makes the view and points the tag at it, in one command",
         %{user: user, person: person} do
      command = uuid()
      {:ok, view} = Views.set_tag_layout(user, person.id, "board", command)

      assert %View{name: nil, layout: "board", rule: rule} = view
      assert rule == %{"tag" => person.id}
      assert %Tag{view_id: view_id} = Tags.get_tag(user, person.id)
      assert view_id == view.id

      assert Repo.aggregate(where(Change, command_id: ^command), :count) == 1

      {:ok, again} = Views.set_tag_layout(user, person.id, "list", uuid())
      assert again.id == view.id and again.layout == "list"
    end

    test "keeps its rule", %{user: user, person: person} do
      {:ok, view} = Views.set_tag_layout(user, person.id, "board", uuid())
      other = tag(user, "Errands")

      assert {:error, changeset} =
               Views.update_view(user, view.id, %{rule: %{"tag" => other.id}}, uuid())

      assert "cannot change on a tag's board" in errors_on(changeset).rule
    end

    test "goes with its tag", %{user: user, person: person} do
      {:ok, view} = Views.set_tag_layout(user, person.id, "board", uuid())
      {:ok, section} = Views.create_section(user, %{name: "Now", view_id: view.id}, uuid())

      {:ok, _} = Tags.delete_tag(user, person.id, uuid())

      refute Views.get_view(user, view.id)
      refute Views.get_section(user, section.id)
    end

    test "a merge gives the duplicate's view to a target without one",
         %{user: user, person: person} do
      dup = tag(user, "People")
      {:ok, view} = Views.set_tag_layout(user, dup.id, "board", uuid())

      {:ok, _} = Tags.merge_tag(user, dup.id, person.id, uuid())

      assert Tags.get_tag(user, person.id).view_id == view.id
      assert Repo.get!(Tag, dup.id).view_id == nil
    end

    test "a merge into a tag with a view discards the duplicate's",
         %{user: user, person: person} do
      dup = tag(user, "People")
      {:ok, kept} = Views.set_tag_layout(user, person.id, "board", uuid())
      {:ok, gone} = Views.set_tag_layout(user, dup.id, "board", uuid())

      {:ok, _} = Tags.merge_tag(user, dup.id, person.id, uuid())

      assert Tags.get_tag(user, person.id).view_id == kept.id
      refute Views.get_view(user, gone.id)
    end
  end

  describe "sections" do
    setup %{user: user, person: person} do
      {:ok, view} = Views.set_tag_layout(user, person.id, "board", uuid())
      %{view: view}
    end

    test "go last, trimmed, at most 50", %{user: user, view: view} do
      a = section(user, view, " Next ")
      b = section(user, view, "Doing")
      assert [^a, ^b] = Views.list_sections(view)
      assert a.name == "Next"

      for n <- 3..50, do: section(user, view, "S#{n}")

      assert {:error, :too_many_sections} =
               Views.create_section(user, %{name: "More", view_id: view.id}, uuid())
    end

    test "the web form refuses a name already used", %{user: user, view: view} do
      section(user, view, "Doing")

      assert {:error, changeset} =
               Views.create_section(user, %{name: "doing", view_id: view.id}, uuid(),
                 unique_name: true
               )

      assert "is already used here" in errors_on(changeset).name
    end

    test "move among the view's sections", %{user: user, view: view} do
      [a, b, c] = for name <- ~w(A B C), do: section(user, view, name)

      {:ok, _} = Views.move_section(user, c.id, nil, uuid())
      {:ok, _} = Views.move_section(user, a.id, b.id, uuid())

      assert Enum.map(Views.list_sections(view), & &1.name) == ~w(C B A)
    end

    test "removing one sends its To-Do cards to the end of the backlog, in order",
         %{user: user, person: person, view: view} do
      doing = section(user, view, "Doing")
      [backlog, one, two, done] = for t <- ~w(B 1 2 D), do: tagged_task(user, t, person)

      place(user, view, backlog, nil)
      place(user, view, one, doing)
      place(user, view, two, doing)
      place(user, view, done, doing)
      {:ok, _} = Tasks.complete_task(user, done.id, uuid())

      {:ok, _} = Views.delete_section(user, doing.id, uuid())

      placements = Views.placements(view)
      assert Enum.all?(placements, fn {_id, p} -> p.section_id == nil end)

      in_order =
        [backlog, one, two]
        |> Enum.map(&placements[&1.id].rank)

      assert in_order == Enum.sort(in_order)
    end
  end

  describe "placements" do
    setup %{user: user, person: person} do
      {:ok, view} = Views.set_tag_layout(user, person.id, "board", uuid())
      %{view: view, doing: section(user, view, "Doing")}
    end

    test "a move writes one row, named by the pair", %{user: user, person: person} = ctx do
      task = tagged_task(user, "Call", person)
      command = uuid()

      {:ok, placement} = Views.move_card(user, ctx.view.id, task.id, ctx.doing.id, nil, command)

      assert placement.id == Placement.id(ctx.view.id, task.id)
      assert placement.section_id == ctx.doing.id
      assert Repo.aggregate(where(Change, command_id: ^command), :count) == 1

      {:ok, moved} = Views.move_card(user, ctx.view.id, task.id, nil, nil, uuid())
      assert moved.id == placement.id and moved.section_id == nil
    end

    test "in order within a column", %{user: user, person: person, view: view, doing: doing} do
      [a, b, c] = for t <- ~w(A B C), do: tagged_task(user, t, person)

      {:ok, _} = Views.move_card(user, view.id, a.id, doing.id, nil, uuid())
      {:ok, _} = Views.move_card(user, view.id, b.id, doing.id, a.id, uuid())
      {:ok, _} = Views.move_card(user, view.id, c.id, doing.id, a.id, uuid())

      placements = Views.placements(view)
      assert Enum.sort_by([a, b, c], &placements[&1.id].rank) |> ids() == ids([a, c, b])
    end

    test "only in a live section of its own view", %{user: user, person: person, view: view} do
      task = tagged_task(user, "Call", person)
      {:ok, other} = Views.create_view(user, %{rule: %{"tag" => person.id}}, uuid())
      elsewhere = section(user, other, "Elsewhere")

      assert {:error, :invalid} = Views.place(user, view.id, task.id, elsewhere.id, "V", uuid())
    end

    test "untagging keeps the placement", %{user: user, person: person} = ctx do
      task = tagged_task(user, "Call", person)
      place(user, ctx.view, task, ctx.doing)

      {:ok, _} = Tags.untag_task(user, task.id, person.id, uuid())
      assert Repo.all(Views.matching_query(user, ctx.view)) == []

      {:ok, _} = Tags.tag_task(user, task.id, person.id, uuid())
      assert Views.placements(ctx.view)[task.id].section_id == ctx.doing.id
    end

    test "deleting the view discards its rows and unlinks the tag",
         %{user: user, person: person} = ctx do
      task = tagged_task(user, "Call", person)
      placement = place(user, ctx.view, task, ctx.doing)

      {:ok, _} = Views.delete_view(user, ctx.view.id, uuid())

      assert Repo.get!(Placement, placement.id).discarded_at
      assert Repo.get!(Section, ctx.doing.id).discarded_at
      assert Tags.get_tag(user, person.id).view_id == nil
    end

    test "a repeating task's next occurrence lands right after it",
         %{user: user, person: person, view: view, doing: doing} do
      due = DateTime.add(DateTime.utc_now(:second), -1, :hour)
      {:ok, task} = Tasks.create_task(user, %{title: "Water plants", due_at: due}, uuid())
      {:ok, _} = Tags.tag_task(user, task.id, person.id, uuid())
      later = tagged_task(user, "Later", person)

      place(user, view, task, doing)
      {:ok, _} = Views.move_card(user, view.id, later.id, doing.id, task.id, uuid())

      rule = %{mode: :on_completion, anchor: :due, interval: 1, frequency: :days}
      {:ok, _} = Recurrence.repeat_task(user, task.id, rule, uuid())
      {:ok, _} = Tasks.complete_task(user, task.id, uuid())

      placements = Views.placements(view)
      [next] = Map.keys(placements) -- [task.id, later.id]
      assert placements[next].section_id == doing.id
      assert placements[next].rank > placements[task.id].rank
      assert placements[next].rank < placements[later.id].rank
    end
  end

  describe "sync" do
    test "pull carries views, sections, placements, and the tag's view",
         %{user: user, person: person} do
      {:ok, view} = Views.set_tag_layout(user, person.id, "board", uuid())
      doing = section(user, view, "Doing")
      task = tagged_task(user, "Call", person)
      place(user, view, task, doing)

      %{rows: rows} = Sync.pull(user, nil)

      assert [%{"rule" => %{"tag" => tag_id}, "layout" => "board", "name" => nil}] = rows["view"]
      assert tag_id == person.id
      assert [%{"name" => "Doing"}] = rows["view_section"]
      assert [%{"task_id" => task_id, "section_id" => section_id}] = rows["view_placement"]
      assert task_id == task.id and section_id == doing.id
      assert [%{"view_id" => view_id}] = rows["tag"]
      assert view_id == view.id
    end

    test "push makes a tag's board", %{user: user, person: person} do
      view_id = uuid()
      section_id = uuid()
      task = tagged_task(user, "Call", person)

      assert [_, _, _, _] =
               results =
               Push.push(user, [
                 insert("view", view_id, %{"rule" => %{"tag" => person.id}, "layout" => "board"}),
                 patch("tag", person.id, %{"view_id" => view_id}),
                 insert("view_section", section_id, %{"name" => "Doing", "view_id" => view_id}),
                 insert("view_placement", Placement.id(view_id, task.id), %{
                   "view_id" => view_id,
                   "task_id" => task.id,
                   "section_id" => section_id,
                   "rank" => "V"
                 })
               ])

      assert Enum.all?(results, &(&1.status == "applied")), inspect(results)
      assert Tags.get_tag(user, person.id).view_id == view_id
      assert Views.placements(Views.get_view(user, view_id))[task.id].section_id == section_id
    end

    test "push refuses a placement id that is not the pair's, and a tag rule change",
         %{user: user, person: person} do
      {:ok, view} = Views.set_tag_layout(user, person.id, "board", uuid())
      task = tagged_task(user, "Call", person)
      other = tag(user, "Errands")

      assert [%{status: "rejected", reason: "invalid_id"}] =
               Push.push(user, [
                 insert("view_placement", uuid(), %{
                   "view_id" => view.id,
                   "task_id" => task.id,
                   "rank" => "V"
                 })
               ])

      assert [%{status: "rejected", reason: "invalid"}] =
               Push.push(user, [patch("view", view.id, %{"rule" => %{"tag" => other.id}})])
    end

    test "a tag points at one view, and one view has one tag", %{user: user, person: person} do
      {:ok, view} = Views.set_tag_layout(user, person.id, "board", uuid())
      other = tag(user, "Errands")

      assert [%{status: "rejected", reason: "invalid"}] =
               Push.push(user, [patch("tag", other.id, %{"view_id" => view.id})])
    end
  end

  defp tag(user, name, parent \\ nil) do
    {:ok, tag} = Tags.create_tag(user, %{name: name, parent_id: parent && parent.id}, uuid())
    tag
  end

  defp tagged_task(user, title, tag) do
    {:ok, task} = Tasks.create_task(user, %{title: title}, uuid())
    {:ok, _} = Tags.tag_task(user, task.id, tag.id, uuid())
    task
  end

  defp section(user, view, name) do
    {:ok, section} = Views.create_section(user, %{name: name, view_id: view.id}, uuid())
    section
  end

  defp place(user, view, task, section) do
    column =
      Views.placements(view)
      |> Map.values()
      |> Enum.filter(&(&1.section_id == (section && section.id)))

    last = column |> Enum.map(& &1.rank) |> Enum.max(fn -> nil end)
    rank = Marskal.Rank.between(last, nil)

    {:ok, placement} =
      Views.place(user, view.id, task.id, section && section.id, rank, uuid())

    placement
  end

  defp insert(entity, id, fields),
    do: %{
      "id" => uuid(),
      "entity" => entity,
      "entity_id" => id,
      "op" => "insert",
      "fields" => fields
    }

  defp patch(entity, id, fields),
    do: %{
      "id" => uuid(),
      "entity" => entity,
      "entity_id" => id,
      "op" => "patch",
      "fields" => fields
    }

  defp ids(records), do: Enum.map(records, & &1.id)
  defp uuid, do: Ecto.UUID.generate(version: 7)
end
