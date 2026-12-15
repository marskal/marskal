defmodule Marskal.Imports.TrelloAdapter do
  @moduledoc """
  Parses a Trello board export (the board menu's "Export as JSON") into an
  import graph (ADR 0013).

  The board is a project drawn as a board, and its lists are its sections
  (ADR 0041). A card is a root task in its list's section. A card marked
  complete is Done, and an archived card is Dropped. A card in an archived
  list is not filed in a section, since a section has no state: it goes to
  the backlog, Dropped, with the list's name in extras. A template card is
  deferred indefinitely.

  A card's due date is Due and its start date is Defer. Its checklists are
  subtasks: one checklist's items go right under the card, and several
  each become a subtask holding their items. The description, the
  attachments past the first link (which is the URL), and the comments go
  in the notes. Labels become tags; a label with no name is named after
  its color, and left out when no card uses it. Members and custom fields stay in extras.

  Source ids are prefixed with their kind. Trello ids are unique across
  boards, so importing several boards keeps them apart.
  """

  alias Marskal.Imports.Graph
  alias Marskal.Imports.Limits
  alias Marskal.Imports.Problems
  alias Marskal.Imports.ProjectNode
  alias Marskal.Imports.SectionNode
  alias Marskal.Imports.TagNode
  alias Marskal.Imports.TaskNode

  @source "trello"

  def key, do: @source

  @doc "Whether the bytes are a Trello board export."
  def match?(bytes) when is_binary(bytes) do
    with "{" <> _ <- String.trim_leading(binary_part(bytes, 0, min(byte_size(bytes), 64))),
         {:ok, board} <- Jason.decode(bytes) do
      board?(board)
    else
      _ -> false
    end
  end

  def match?(_bytes), do: false

  defp board?(%{"id" => id, "lists" => lists, "cards" => cards})
       when is_binary(id) and is_list(lists) and is_list(cards),
       do: true

  defp board?(_board), do: false

  def parse(payload) when is_binary(payload) do
    board =
      case Jason.decode(payload) do
        {:ok, board} -> if board?(board), do: board
        _ -> nil
      end

    unless board, do: raise(ArgumentError, "This Trello board could not be read.")

    lists = list(board, "lists")
    cards = list(board, "cards")
    checklists = list(board, "checklists")
    labels = list(board, "labels")

    items = Enum.sum_by(checklists, &length(list(&1, "checkItems")))

    if length(lists) + length(cards) + length(checklists) + items + length(labels) >
         %Limits{}.records do
      raise ArgumentError, "This Trello board has too many items."
    end

    project_id = "board:" <> board["id"]
    lists_by_id = Map.new(lists, &{&1["id"], &1})
    {tag_nodes, tag_ids} = tags(labels, cards)
    actions = actions(list(board, "actions"))
    checklists = checklists |> Enum.sort_by(&pos/1) |> Enum.group_by(& &1["idCard"])
    custom_fields = Map.new(list(board, "customFields"), &{&1["id"], &1})
    members = Map.new(list(board, "members"), &{&1["id"], &1})

    context = %{
      project_id: project_id,
      lists: lists_by_id,
      tags: tag_ids,
      actions: actions,
      checklists: checklists,
      custom_fields: custom_fields,
      members: members
    }

    %Graph{
      source: @source,
      projects: [project(board, project_id)],
      sections: sections(lists, project_id),
      tags: tag_nodes,
      tasks:
        cards
        |> Enum.sort_by(&{pos(lists_by_id[&1["idList"]] || %{}), pos(&1)})
        |> Enum.flat_map(&card_tasks(&1, context))
    }
    |> Graph.fit_sections()
    |> Problems.mark("Trello")
  end

  def parse(_payload), do: raise(ArgumentError, "This Trello board could not be read.")

  defp project(board, id) do
    %ProjectNode{
      source_id: id,
      title: blank(board["name"], "Untitled board"),
      notes: text(board["desc"]),
      layout: "board",
      state: if(board["closed"] == true, do: "dropped", else: "to_do"),
      extras: put_extra(%{}, "url", board["url"])
    }
  end

  defp sections(lists, project_id) do
    for row <- lists, row["closed"] != true, is_binary(row["id"]) do
      %SectionNode{
        source_id: "list:" <> row["id"],
        name: blank(row["name"], "Untitled"),
        project_source_id: project_id,
        rank: pos(row)
      }
    end
  end

  # Labels with the same name, or the same color and no name, are one tag.
  # Every board starts with six colors and no names, so a label with no
  # name that no card uses is left out.
  defp tags(labels, cards) do
    used = cards |> Enum.flat_map(&List.wrap(&1["idLabels"])) |> MapSet.new()

    named =
      for row <- labels,
          is_binary(row["id"]),
          text(row["name"]) || MapSet.member?(used, row["id"]),
          name = label_name(row) do
        {row["id"], name}
      end

    first = named |> Enum.uniq_by(fn {_id, name} -> key(name) end)
    by_key = Map.new(first, fn {id, name} -> {key(name), "label:" <> id} end)

    nodes =
      first
      |> Enum.with_index()
      |> Enum.map(fn {{id, name}, rank} ->
        %TagNode{source_id: "label:" <> id, name: name, state: "active", rank: rank}
      end)

    {nodes, Map.new(named, fn {id, name} -> {id, by_key[key(name)]} end)}
  end

  defp label_name(row) do
    case {text(row["name"]), row["color"]} do
      {nil, color} when is_binary(color) and color != "" -> color_name(color)
      {name, _color} -> name
    end
  end

  # "green" is Green, and "green_dark" is Dark green, as Trello names them.
  defp color_name(color) do
    case String.split(color, "_", parts: 2) do
      [hue, shade] -> String.capitalize(shade) <> " " <> hue
      [hue] -> String.capitalize(hue)
    end
  end

  defp key(name), do: name |> String.normalize(:nfc) |> String.downcase()

  # Comments by card, oldest first, and when each card was last completed
  # or archived.
  defp actions(rows) do
    rows = Enum.sort_by(rows, &(&1["date"] || ""))

    Enum.reduce(rows, %{comments: %{}, done: %{}, closed: %{}}, fn row, acc ->
      card = get_in(row, ["data", "card"]) || %{}
      id = card["id"]

      case {row["type"], card} do
        {"commentCard", _} when is_binary(id) ->
          comment = {row["date"], get_in(row, ["memberCreator", "fullName"]), row["data"]["text"]}
          update_in(acc, [:comments, Access.key(id, [])], &(&1 ++ [comment]))

        {"updateCard", %{"dueComplete" => true}} when is_binary(id) ->
          put_in(acc, [:done, id], row["date"])

        {"updateCard", %{"closed" => true}} when is_binary(id) ->
          put_in(acc, [:closed, id], row["date"])

        _ ->
          acc
      end
    end)
  end

  defp card_tasks(card, context) do
    if is_binary(card["id"]), do: [card_node(card, context) | subtasks(card, context)], else: []
  end

  defp card_node(card, context) do
    id = card["id"]
    list = context.lists[card["idList"]]
    archived_list? = list != nil and list["closed"] == true
    state = card_state(card, archived_list?)
    {url, other_attachments} = attachments(card)

    %TaskNode{
      source_id: "card:" <> id,
      title: blank(card["name"], "Untitled"),
      notes:
        join([
          text(card["desc"]),
          attachment_notes(other_attachments),
          comment_notes(context.actions.comments[id])
        ]),
      url: url,
      inbox: false,
      project_source_id: context.project_id,
      section_source_id: if(list && not archived_list?, do: "list:" <> list["id"]),
      state: state,
      defer_until: card["start"],
      due: card["due"],
      deferred_indefinitely: card["isTemplate"] == true,
      resolved_at: resolved_at(card, state, context.actions),
      tag_source_ids:
        card
        |> Map.get("idLabels", [])
        |> List.wrap()
        |> Enum.map(&context.tags[&1])
        |> Enum.reject(&is_nil/1)
        |> Enum.uniq(),
      extras:
        %{}
        |> put_extra("url", card["shortUrl"] || card["url"])
        |> put_extra("list", if(archived_list?, do: list["name"]))
        |> put_extra("members", member_names(card, context.members))
        |> put_extra("custom_fields", custom_fields(card, context.custom_fields))
    }
  end

  defp card_state(card, archived_list?) do
    cond do
      card["dueComplete"] == true -> "done"
      card["closed"] == true or archived_list? -> "dropped"
      true -> "to_do"
    end
  end

  defp resolved_at(_card, "to_do", _actions), do: nil

  defp resolved_at(card, state, actions) do
    by = if state == "done", do: actions.done, else: actions.closed
    by[card["id"]] || card["dateLastActivity"]
  end

  # One checklist's items go under the card; several each get a subtask.
  defp subtasks(card, context) do
    parent = "card:" <> card["id"]

    case Map.get(context.checklists, card["id"], []) do
      [checklist] ->
        items(checklist, parent, context)

      checklists ->
        Enum.flat_map(checklists, fn checklist ->
          id = "checklist:" <> checklist["id"]
          items = items(checklist, id, context)

          done? = items != [] and Enum.all?(items, &(&1.state == "done"))

          node = %TaskNode{
            source_id: id,
            title: blank(checklist["name"], "Checklist"),
            inbox: false,
            project_source_id: context.project_id,
            parent_source_id: parent,
            state: if(done?, do: "done", else: "to_do")
          }

          [node | items]
        end)
    end
  end

  defp items(checklist, parent, context) do
    for item <- checklist |> list("checkItems") |> Enum.sort_by(&pos/1), is_binary(item["id"]) do
      %TaskNode{
        source_id: "item:" <> item["id"],
        title: blank(item["name"], "Untitled"),
        inbox: false,
        project_source_id: context.project_id,
        parent_source_id: parent,
        state: if(item["state"] == "complete", do: "done", else: "to_do"),
        due: item["due"]
      }
    end
  end

  # The first web link is the card's URL; the other attachments, uploaded
  # files too, are listed in its notes.
  defp attachments(card) do
    rows = card |> list("attachments") |> Enum.filter(&web_url?(&1["url"]))

    case Enum.find_index(rows, &(&1["isUpload"] != true)) do
      nil -> {nil, rows}
      index -> {Enum.at(rows, index)["url"], List.delete_at(rows, index)}
    end
  end

  defp web_url?(url) when is_binary(url),
    do:
      match?(
        %URI{scheme: scheme, host: host}
        when scheme in ["http", "https"] and host not in [nil, ""],
        URI.parse(url)
      )

  defp web_url?(_url), do: false

  defp attachment_notes([]), do: nil

  defp attachment_notes(rows) do
    lines = Enum.map(rows, fn row -> "- [#{blank(row["name"], row["url"])}](#{row["url"]})" end)
    Enum.join(["Attachments:" | lines], "\n")
  end

  defp comment_notes(nil), do: nil

  defp comment_notes(comments) do
    blocks =
      for {date, author, body} <- comments, body = text(body), body != nil do
        heading = [author, day(date)] |> Enum.reject(&is_nil/1) |> Enum.join(", ")
        if heading == "", do: body, else: heading <> ":\n" <> body
      end

    if blocks != [], do: Enum.join(["Comments:" | blocks], "\n\n")
  end

  defp day(date) when is_binary(date), do: String.slice(date, 0, 10)
  defp day(_date), do: nil

  defp member_names(card, members) do
    card
    |> Map.get("idMembers", [])
    |> List.wrap()
    |> Enum.map(&get_in(members, [&1, "fullName"]))
    |> Enum.reject(&is_nil/1)
    |> then(&if(&1 == [], do: nil, else: &1))
  end

  defp custom_fields(card, fields) do
    values =
      for item <- list(card, "customFieldItems"),
          field = fields[item["idCustomField"]],
          is_map(field),
          value = custom_value(item, field),
          value != nil,
          into: %{} do
        {field["name"] || item["idCustomField"], value}
      end

    if values != %{}, do: values
  end

  defp custom_value(%{"idValue" => id}, field) when is_binary(id) do
    field
    |> list("options")
    |> Enum.find_value(&(&1["id"] == id && get_in(&1, ["value", "text"])))
  end

  defp custom_value(%{"value" => %{} = value}, _field), do: value |> Map.values() |> List.first()
  defp custom_value(_item, _field), do: nil

  defp join(parts) do
    case Enum.reject(parts, &is_nil/1) do
      [] -> nil
      parts -> Enum.join(parts, "\n\n")
    end
  end

  defp pos(%{"pos" => pos}) when is_number(pos), do: pos
  defp pos(_row), do: 0

  defp list(map, key) do
    case map[key] do
      rows when is_list(rows) -> Enum.filter(rows, &is_map/1)
      _ -> []
    end
  end

  defp text(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp text(_value), do: nil

  defp blank(value, fallback), do: text(value) || fallback

  defp put_extra(map, _key, nil), do: map
  defp put_extra(map, key, value), do: Map.put(map, key, value)
end
