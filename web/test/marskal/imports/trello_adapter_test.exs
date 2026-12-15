defmodule Marskal.Imports.TrelloAdapterTest do
  use ExUnit.Case, async: true

  alias Marskal.Imports.TrelloAdapter

  test "recognizes a board export" do
    assert TrelloAdapter.match?(TrelloBoard.json())
    assert TrelloAdapter.match?("\n  " <> TrelloBoard.json())
    refute TrelloAdapter.match?(Jason.encode!(%{"items" => []}))
    refute TrelloAdapter.match?("PK\x03\x04 not json")
    refute TrelloAdapter.match?("")
  end

  test "a board is a project drawn as a board, and its open lists are sections" do
    graph = TrelloAdapter.parse(TrelloBoard.json())

    assert graph.source == "trello"
    assert graph.folders == []

    assert [board] = graph.projects
    assert board.source_id == "board:b0000000000000000000kit"
    assert board.title == "Kitchen"
    assert board.notes == "Renovate before spring."
    assert board.layout == "board"
    assert board.state == "to_do"
    assert board.extras["url"] == "https://trello.marskal.example/b/kit/kitchen"

    assert graph.sections |> Enum.sort_by(& &1.rank) |> Enum.map(& &1.name) ==
             ["Ideas", "Doing", "Done"]

    assert Enum.all?(graph.sections, &(&1.project_source_id == board.source_id))
  end

  test "labels are tags, named after their color when they have no name" do
    # Yellow has no name and no card uses it.
    graph = TrelloAdapter.parse(TrelloBoard.json())

    assert Enum.map(graph.tags, & &1.name) == ["Urgent", "Green", "Light sky"]

    tiles = task(graph, "Pick tiles")
    # "urgent" in orange is the same tag as "Urgent" in red.
    assert tiles.tag_source_ids == ["label:lab-urgent", "label:lab-green"]
    assert task(graph, "Measure walls").tag_source_ids == ["label:lab-sky"]
  end

  test "cards are root tasks in their list's section, in board order" do
    graph = TrelloAdapter.parse(TrelloBoard.json())
    roots = Enum.filter(graph.tasks, &is_nil(&1.parent_source_id))

    assert Enum.map(roots, & &1.title) == [
             "Measure walls",
             "Pick tiles",
             "Call plumber",
             "Sell old fridge",
             "Weekly site visit",
             "Order cabinets",
             "Paint the ceiling green"
           ]

    tiles = task(graph, "Pick tiles")
    assert tiles.section_source_id == "list:list-ideas"
    assert tiles.project_source_id == "board:b0000000000000000000kit"
    refute tiles.inbox
    assert tiles.state == "to_do"
    assert tiles.due == "2027-01-10T16:00:00.000Z"
    assert tiles.defer_until == "2027-01-03T08:00:00.000Z"
    assert tiles.url == "https://tiles.marskal.example/catalogue"
    assert tiles.extras["members"] == ["Ada Lovelace"]
    assert tiles.extras["custom_fields"] == %{"Budget" => "1200", "Room" => "Kitchen"}
    assert tiles.extras["url"] == "https://trello.marskal.example/c/tiles"
  end

  test "complete, archived, and template cards" do
    graph = TrelloAdapter.parse(TrelloBoard.json())

    cabinets = task(graph, "Order cabinets")
    assert cabinets.state == "done"
    assert cabinets.resolved_at == "2026-12-05T15:30:00.000Z"

    fridge = task(graph, "Sell old fridge")
    assert fridge.state == "dropped"
    assert fridge.resolved_at == "2026-12-07T12:00:00.000Z"
    assert fridge.section_source_id == "list:list-doing"

    paint = task(graph, "Paint the ceiling green")
    assert paint.state == "dropped"
    assert paint.section_source_id == nil
    assert paint.extras["list"] == "Old ideas"
    assert paint.resolved_at == "2026-10-01T10:00:00.000Z"

    template = task(graph, "Weekly site visit")
    assert template.state == "to_do"
    assert template.deferred_indefinitely
  end

  test "notes hold the description, the other attachments, and the comments" do
    graph = TrelloAdapter.parse(TrelloBoard.json())

    assert task(graph, "Pick tiles").notes == """
           Matte, not glossy.

           Comments:

           Ada Lovelace, 2026-12-01:
           Ask about grout too.

           Ada Lovelace, 2026-12-02:
           The shop closes at five.\
           """

    plumber = task(graph, "Call plumber")
    assert plumber.url == "https://plumber.marskal.example/quote"

    assert plumber.notes ==
             "Attachments:\n- [sink.jpg](https://trello.marskal.example/attachments/sink.jpg)"

    assert task(graph, "Measure walls").notes == nil
  end

  test "one checklist's items go under the card; several each get a subtask" do
    graph = TrelloAdapter.parse(TrelloBoard.json())

    tiles = children(graph, "card:card-tiles")
    assert Enum.map(tiles, & &1.title) == ["Visit the shop", "Order samples"]
    assert Enum.map(tiles, & &1.state) == ["done", "to_do"]
    assert Enum.all?(tiles, &is_nil(&1.section_source_id))

    plumber = children(graph, "card:card-plumber")
    assert Enum.map(plumber, & &1.title) == ["Before", "After"]
    assert Enum.map(plumber, & &1.state) == ["done", "to_do"]

    assert [water] = children(graph, "checklist:cl-before")
    assert water.title == "Turn off the water"
    assert water.due == "2026-12-03T07:00:00.000Z"
    assert water.project_source_id == "board:b0000000000000000000kit"
  end

  test "an archived board is dropped" do
    graph =
      TrelloBoard.board()
      |> Map.put("closed", true)
      |> Jason.encode!()
      |> TrelloAdapter.parse()

    assert [%{state: "dropped"}] = graph.projects
  end

  test "a file that is not a board fails" do
    assert_raise ArgumentError, ~r/could not be read/, fn ->
      TrelloAdapter.parse(Jason.encode!(%{"name" => "x"}))
    end
  end

  defp task(graph, title), do: Enum.find(graph.tasks, &(&1.title == title))

  defp children(graph, parent),
    do: Enum.filter(graph.tasks, &(&1.parent_source_id == parent))
end
