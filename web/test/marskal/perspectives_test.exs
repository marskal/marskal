defmodule Marskal.PerspectivesTest do
  use Marskal.DataCase, async: true

  alias Marskal.AccountsFixtures
  alias Marskal.Changes.Change
  alias Marskal.Perspectives
  alias Marskal.Perspectives.Perspective
  alias Marskal.Perspectives.Placement
  alias Marskal.Perspectives.Rule
  alias Marskal.Perspectives.Section
  alias Marskal.Projects
  alias Marskal.Recurrence
  alias Marskal.Repo
  alias Marskal.Sync
  alias Marskal.Sync.Push
  alias Marskal.Tags
  alias Marskal.Tags.Tag
  alias Marskal.Tasks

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

  describe "perspectives" do
    test "a perspective's rule names the user's own tags", %{user: user, person: person} do
      other = AccountsFixtures.user_fixture()

      assert {:error, changeset} =
               Perspectives.create_perspective(other, %{rule: %{"tag" => person.id}}, uuid())

      assert "must name your own tags" in errors_on(changeset).rule

      assert {:error, changeset} =
               Perspectives.create_perspective(user, %{rule: %{"soon" => true}}, uuid())

      assert "uses an operator this version does not know" in errors_on(changeset).rule

      assert {:ok, %Perspective{layout: "list", rank: rank}} =
               Perspectives.create_perspective(
                 user,
                 %{name: "People", rule: %{"tag" => person.id}},
                 uuid()
               )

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

      {:ok, perspective} =
        Perspectives.create_perspective(user, %{rule: %{"tag" => person.id}}, uuid())

      assert ids(Repo.all(Perspectives.matching_query(user, perspective))) ==
               ids([own, child, in_project])
    end

    test "a merged tag stands for the one it went into, a deleted one for nothing",
         %{user: user, person: person} do
      dup = tag(user, "People")
      task = tagged_task(user, "Call", person)

      {:ok, perspective} =
        Perspectives.create_perspective(user, %{rule: %{"tag" => dup.id}}, uuid())

      {:ok, _} = Tags.merge_tag(user, dup.id, person.id, uuid())
      assert ids(Repo.all(Perspectives.matching_query(user, perspective))) == [task.id]

      {:ok, _} = Tags.delete_tag(user, person.id, uuid())
      assert Repo.all(Perspectives.matching_query(user, perspective)) == []
    end
  end

  describe "a tag's board" do
    test "the first switch makes the perspective and points the tag at it, in one command",
         %{user: user, person: person} do
      command = uuid()
      {:ok, perspective} = Perspectives.set_tag_layout(user, person.id, "board", command)

      assert %Perspective{name: nil, layout: "board", rule: rule} = perspective
      assert rule == %{"tag" => person.id}
      assert %Tag{perspective_id: perspective_id} = Tags.get_tag(user, person.id)
      assert perspective_id == perspective.id

      assert Repo.aggregate(where(Change, command_id: ^command), :count) == 1

      {:ok, again} = Perspectives.set_tag_layout(user, person.id, "list", uuid())
      assert again.id == perspective.id and again.layout == "list"
    end

    test "keeps its rule", %{user: user, person: person} do
      {:ok, perspective} = Perspectives.set_tag_layout(user, person.id, "board", uuid())
      other = tag(user, "Errands")

      assert {:error, changeset} =
               Perspectives.update_perspective(
                 user,
                 perspective.id,
                 %{rule: %{"tag" => other.id}},
                 uuid()
               )

      assert "cannot change on a tag's board" in errors_on(changeset).rule
    end

    test "goes with its tag", %{user: user, person: person} do
      {:ok, perspective} = Perspectives.set_tag_layout(user, person.id, "board", uuid())

      {:ok, section} =
        Perspectives.create_section(user, %{name: "Now", perspective_id: perspective.id}, uuid())

      {:ok, _} = Tags.delete_tag(user, person.id, uuid())

      refute Perspectives.get_perspective(user, perspective.id)
      refute Perspectives.get_section(user, section.id)
    end

    test "a merge gives the duplicate's perspective to a target without one",
         %{user: user, person: person} do
      dup = tag(user, "People")
      {:ok, perspective} = Perspectives.set_tag_layout(user, dup.id, "board", uuid())

      {:ok, _} = Tags.merge_tag(user, dup.id, person.id, uuid())

      assert Tags.get_tag(user, person.id).perspective_id == perspective.id
      assert Repo.get!(Tag, dup.id).perspective_id == nil
    end

    test "a merge into a tag with a perspective discards the duplicate's",
         %{user: user, person: person} do
      dup = tag(user, "People")
      {:ok, kept} = Perspectives.set_tag_layout(user, person.id, "board", uuid())
      {:ok, gone} = Perspectives.set_tag_layout(user, dup.id, "board", uuid())

      {:ok, _} = Tags.merge_tag(user, dup.id, person.id, uuid())

      assert Tags.get_tag(user, person.id).perspective_id == kept.id
      refute Perspectives.get_perspective(user, gone.id)
    end
  end

  describe "sections" do
    setup %{user: user, person: person} do
      {:ok, perspective} = Perspectives.set_tag_layout(user, person.id, "board", uuid())
      %{perspective: perspective}
    end

    test "go last, trimmed, at most 50", %{user: user, perspective: perspective} do
      a = section(user, perspective, " Next ")
      b = section(user, perspective, "Doing")
      assert [^a, ^b] = Perspectives.list_sections(perspective)
      assert a.name == "Next"

      for n <- 3..50, do: section(user, perspective, "S#{n}")

      assert {:error, :too_many_sections} =
               Perspectives.create_section(
                 user,
                 %{name: "More", perspective_id: perspective.id},
                 uuid()
               )
    end

    test "the web form refuses a name already used", %{user: user, perspective: perspective} do
      section(user, perspective, "Doing")

      assert {:error, changeset} =
               Perspectives.create_section(
                 user,
                 %{name: "doing", perspective_id: perspective.id},
                 uuid(),
                 unique_name: true
               )

      assert "is already used here" in errors_on(changeset).name
    end

    test "move among the perspective's sections", %{user: user, perspective: perspective} do
      [a, b, c] = for name <- ~w(A B C), do: section(user, perspective, name)

      {:ok, _} = Perspectives.move_section(user, c.id, nil, uuid())
      {:ok, _} = Perspectives.move_section(user, a.id, b.id, uuid())

      assert Enum.map(Perspectives.list_sections(perspective), & &1.name) == ~w(C B A)
    end

    test "removing one sends its To-Do cards to the end of the backlog, in order",
         %{user: user, person: person, perspective: perspective} do
      doing = section(user, perspective, "Doing")
      [backlog, one, two, done] = for t <- ~w(B 1 2 D), do: tagged_task(user, t, person)

      place(user, perspective, backlog, nil)
      place(user, perspective, one, doing)
      place(user, perspective, two, doing)
      place(user, perspective, done, doing)
      {:ok, _} = Tasks.complete_task(user, done.id, uuid())

      {:ok, _} = Perspectives.delete_section(user, doing.id, uuid())

      placements = Perspectives.placements(perspective)
      assert Enum.all?(placements, fn {_id, p} -> p.section_id == nil end)

      in_order =
        [backlog, one, two]
        |> Enum.map(&placements[&1.id].rank)

      assert in_order == Enum.sort(in_order)
    end
  end

  describe "placements" do
    setup %{user: user, person: person} do
      {:ok, perspective} = Perspectives.set_tag_layout(user, person.id, "board", uuid())
      %{perspective: perspective, doing: section(user, perspective, "Doing")}
    end

    test "a move writes one row, named by the pair", %{user: user, person: person} = ctx do
      task = tagged_task(user, "Call", person)
      command = uuid()

      {:ok, placement} =
        Perspectives.move_card(user, ctx.perspective.id, task.id, ctx.doing.id, nil, command)

      assert placement.id == Placement.id(ctx.perspective.id, task.id)
      assert placement.section_id == ctx.doing.id
      assert Repo.aggregate(where(Change, command_id: ^command), :count) == 1

      {:ok, moved} = Perspectives.move_card(user, ctx.perspective.id, task.id, nil, nil, uuid())
      assert moved.id == placement.id and moved.section_id == nil
    end

    test "in order within a column", %{
      user: user,
      person: person,
      perspective: perspective,
      doing: doing
    } do
      [a, b, c] = for t <- ~w(A B C), do: tagged_task(user, t, person)

      {:ok, _} = Perspectives.move_card(user, perspective.id, a.id, doing.id, nil, uuid())
      {:ok, _} = Perspectives.move_card(user, perspective.id, b.id, doing.id, a.id, uuid())
      {:ok, _} = Perspectives.move_card(user, perspective.id, c.id, doing.id, a.id, uuid())

      placements = Perspectives.placements(perspective)
      assert Enum.sort_by([a, b, c], &placements[&1.id].rank) |> ids() == ids([a, c, b])
    end

    test "put among the unplaced backlog cards, a card files those ahead of it", %{
      user: user,
      person: person,
      perspective: perspective,
      doing: doing
    } do
      [a, b, c, d] = for t <- ~w(A B C D), do: tagged_task(user, t, person)
      {:ok, _} = Perspectives.move_card(user, perspective.id, d.id, doing.id, nil, uuid())
      command = uuid()

      # The backlog shows A B C, none placed; D goes between A and B.
      {:ok, _} = Perspectives.move_card(user, perspective.id, d.id, nil, a.id, command)

      placements = Perspectives.placements(perspective)
      assert Map.keys(placements) |> Enum.sort() == ids([a, d]) |> Enum.sort()
      assert backlog(user, perspective) == ids([a, d, b, c])
      assert Repo.aggregate(where(Change, command_id: ^command), :count) == 1

      # Before C files B; last files them all.
      {:ok, _} = Perspectives.move_card(user, perspective.id, d.id, nil, {:before, c.id}, uuid())
      assert backlog(user, perspective) == ids([a, b, d, c])

      {:ok, _} = Perspectives.move_card(user, perspective.id, a.id, nil, :last, uuid())
      assert backlog(user, perspective) == ids([b, d, c, a])
      assert map_size(Perspectives.placements(perspective)) == 4
    end

    test "a card goes before a placed one, and not after one in another column", %{
      user: user,
      person: person,
      perspective: perspective,
      doing: doing
    } do
      [a, b] = for t <- ~w(A B), do: tagged_task(user, t, person)
      {:ok, _} = Perspectives.move_card(user, perspective.id, a.id, doing.id, nil, uuid())

      {:ok, _} =
        Perspectives.move_card(user, perspective.id, b.id, doing.id, {:before, a.id}, uuid())

      assert column(perspective, doing.id) == ids([b, a])

      c = tagged_task(user, "C", person)

      assert {:error, :not_a_sibling} =
               Perspectives.move_card(user, perspective.id, c.id, nil, a.id, uuid())
    end

    test "only in a live section of its own perspective", %{
      user: user,
      person: person,
      perspective: perspective
    } do
      task = tagged_task(user, "Call", person)
      {:ok, other} = Perspectives.create_perspective(user, %{rule: %{"tag" => person.id}}, uuid())
      elsewhere = section(user, other, "Elsewhere")

      assert {:error, :invalid} =
               Perspectives.place(user, perspective.id, task.id, elsewhere.id, "V", uuid())
    end

    test "untagging keeps the placement", %{user: user, person: person} = ctx do
      task = tagged_task(user, "Call", person)
      place(user, ctx.perspective, task, ctx.doing)

      {:ok, _} = Tags.untag_task(user, task.id, person.id, uuid())
      assert Repo.all(Perspectives.matching_query(user, ctx.perspective)) == []

      {:ok, _} = Tags.tag_task(user, task.id, person.id, uuid())
      assert Perspectives.placements(ctx.perspective)[task.id].section_id == ctx.doing.id
    end

    test "deleting the perspective discards its rows and unlinks the tag",
         %{user: user, person: person} = ctx do
      task = tagged_task(user, "Call", person)
      placement = place(user, ctx.perspective, task, ctx.doing)

      {:ok, _} = Perspectives.delete_perspective(user, ctx.perspective.id, uuid())

      assert Repo.get!(Placement, placement.id).discarded_at
      assert Repo.get!(Section, ctx.doing.id).discarded_at
      assert Tags.get_tag(user, person.id).perspective_id == nil
    end

    test "a repeating task's next occurrence lands right after it",
         %{user: user, person: person, perspective: perspective, doing: doing} do
      due = DateTime.add(DateTime.utc_now(:second), -1, :hour)
      {:ok, task} = Tasks.create_task(user, %{title: "Water plants", due_at: due}, uuid())
      {:ok, _} = Tags.tag_task(user, task.id, person.id, uuid())
      later = tagged_task(user, "Later", person)

      place(user, perspective, task, doing)
      {:ok, _} = Perspectives.move_card(user, perspective.id, later.id, doing.id, task.id, uuid())

      rule = %{mode: :on_completion, anchor: :due, interval: 1, frequency: :days}
      {:ok, _} = Recurrence.repeat_task(user, task.id, rule, uuid())
      {:ok, _} = Tasks.complete_task(user, task.id, uuid())

      placements = Perspectives.placements(perspective)
      [next] = Map.keys(placements) -- [task.id, later.id]
      assert placements[next].section_id == doing.id
      assert placements[next].rank > placements[task.id].rank
      assert placements[next].rank < placements[later.id].rank
    end
  end

  describe "the board" do
    test "cards are the matching tasks no other card holds, with what they hold", %{
      user: user,
      person: person
    } do
      {:ok, perspective} = Perspectives.set_tag_layout(user, person.id, "board", uuid())
      wife = tag(user, "Wife", person)

      card = tagged_task(user, "Card", person)
      inside = tagged_task(user, "Inside", wife)
      {:ok, _} = Tasks.place_task(user, inside.id, card.id, nil, uuid())
      {:ok, plain} = Tasks.create_task(user, %{title: "Plain", parent_id: card.id}, uuid())

      {:ok, parent} = Tasks.create_task(user, %{title: "Parent"}, uuid())
      own = tagged_task(user, "Own card", wife)
      {:ok, _} = Tasks.place_task(user, own.id, parent.id, nil, uuid())

      {:ok, done} = Tasks.create_task(user, %{title: "Done"}, uuid())
      {:ok, _} = Tags.tag_task(user, done.id, person.id, uuid())
      {:ok, _} = Tasks.complete_task(user, done.id, uuid())

      {:ok, _} = Perspectives.move_card(user, perspective.id, own.id, nil, nil, uuid())

      board = Perspectives.board(user, perspective, [])
      assert ids(board.cards) == ids([own, card])
      assert Enum.sort(ids(board.below)) == Enum.sort(ids([inside, plain]))

      assert ids(Perspectives.board(user, perspective, [:done]).cards) == ids([own, card, done])
    end
  end

  describe "sync" do
    test "pull carries perspectives, sections, placements, and the tag's perspective",
         %{user: user, person: person} do
      {:ok, perspective} = Perspectives.set_tag_layout(user, person.id, "board", uuid())
      doing = section(user, perspective, "Doing")
      task = tagged_task(user, "Call", person)
      place(user, perspective, task, doing)

      %{rows: rows} = Sync.pull(user, nil)

      assert [%{"rule" => %{"tag" => tag_id}, "layout" => "board", "name" => nil}] =
               rows["perspective"]

      assert tag_id == person.id
      assert [%{"name" => "Doing"}] = rows["perspective_section"]
      assert [%{"task_id" => task_id, "section_id" => section_id}] = rows["perspective_placement"]
      assert task_id == task.id and section_id == doing.id
      assert [%{"perspective_id" => perspective_id}] = rows["tag"]
      assert perspective_id == perspective.id
    end

    test "push makes a tag's board", %{user: user, person: person} do
      perspective_id = uuid()
      section_id = uuid()
      task = tagged_task(user, "Call", person)

      assert [_, _, _, _] =
               results =
               Push.push(user, [
                 insert("perspective", perspective_id, %{
                   "rule" => %{"tag" => person.id},
                   "layout" => "board"
                 }),
                 patch("tag", person.id, %{"perspective_id" => perspective_id}),
                 insert("perspective_section", section_id, %{
                   "name" => "Doing",
                   "perspective_id" => perspective_id
                 }),
                 insert("perspective_placement", Placement.id(perspective_id, task.id), %{
                   "perspective_id" => perspective_id,
                   "task_id" => task.id,
                   "section_id" => section_id,
                   "rank" => "V"
                 })
               ])

      assert Enum.all?(results, &(&1.status == "applied")), inspect(results)
      assert Tags.get_tag(user, person.id).perspective_id == perspective_id

      assert Perspectives.placements(Perspectives.get_perspective(user, perspective_id))[task.id].section_id ==
               section_id
    end

    test "push refuses a placement id that is not the pair's, and a tag rule change",
         %{user: user, person: person} do
      {:ok, perspective} = Perspectives.set_tag_layout(user, person.id, "board", uuid())
      task = tagged_task(user, "Call", person)
      other = tag(user, "Errands")

      assert [%{status: "rejected", reason: "invalid_id"}] =
               Push.push(user, [
                 insert("perspective_placement", uuid(), %{
                   "perspective_id" => perspective.id,
                   "task_id" => task.id,
                   "rank" => "V"
                 })
               ])

      assert [%{status: "rejected", reason: "invalid"}] =
               Push.push(user, [
                 patch("perspective", perspective.id, %{"rule" => %{"tag" => other.id}})
               ])
    end

    test "a tag points at one perspective, and one perspective has one tag", %{
      user: user,
      person: person
    } do
      {:ok, perspective} = Perspectives.set_tag_layout(user, person.id, "board", uuid())
      other = tag(user, "Errands")

      assert [%{status: "rejected", reason: "invalid"}] =
               Push.push(user, [patch("tag", other.id, %{"perspective_id" => perspective.id})])

      assert {:error, changeset} =
               other
               |> Tag.update_changeset(user, %{perspective_id: perspective.id}, fn _ -> "a" end)
               |> Repo.update()

      assert {"is already a tag's perspective", _} = changeset.errors[:perspective_id]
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

  defp section(user, perspective, name) do
    {:ok, section} =
      Perspectives.create_section(user, %{name: name, perspective_id: perspective.id}, uuid())

    section
  end

  defp place(user, perspective, task, section) do
    column =
      Perspectives.placements(perspective)
      |> Map.values()
      |> Enum.filter(&(&1.section_id == (section && section.id)))

    last = column |> Enum.map(& &1.rank) |> Enum.max(fn -> nil end)
    rank = Marskal.Rank.between(last, nil)

    {:ok, placement} =
      Perspectives.place(user, perspective.id, task.id, section && section.id, rank, uuid())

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

  # The cards in a column of the board, in order: the backlog for nil.
  defp column(perspective, section_id) do
    %{cards: cards, placements: placements} =
      Perspectives.board(Repo.get!(Marskal.Accounts.User, perspective.user_id), perspective, [])

    for card <- cards,
        (placements[card.id] && placements[card.id].section_id) == section_id,
        do: card.id
  end

  defp backlog(_user, perspective), do: column(perspective, nil)

  defp ids(records), do: Enum.map(records, & &1.id)
  defp uuid, do: Ecto.UUID.generate(version: 7)
end
