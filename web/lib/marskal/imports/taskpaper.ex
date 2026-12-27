defmodule Marskal.Imports.Taskpaper do
  @moduledoc """
  Reads a TaskPaper outline (ADR 0013).

  A project ends with a colon, then optional tags. A task starts with a
  dash, `*`, or `+` and a space, or is a dash alone. Any other line is a
  note under the nearest shallower item. How far a line is indented is only
  compared with the lines around it, a tab being four columns, so any
  steady indent nests.

  A tag is `@name` or `@name(value)` between whitespace; `)`, `(`, `\\`,
  and `,` are escaped in a value. The tags at the end of a line are taken
  out of its text; one inside a sentence is read and stays there too. A
  leading `\\` keeps a note that would otherwise be a task or a project.
  Tags on the item's own line are its `tags`, and those in its notes are
  its `note_tags`.
  TaskPaper has no escape for `@`, so a word joiner (U+2060) before one
  keeps it from being a tag; reading drops the joiner.
  """

  @guard "\u2060"
  @tab 4

  @outline "This file is not a TaskPaper outline. A task starts with a dash, and a project ends with a colon."

  defstruct type: :task, text: "", notes: "", tags: [], note_tags: [], children: [], depth: 0

  @doc "Whether the first lines hold a task or a project. Invalid UTF-8 does not."
  def outline?(bytes) when is_binary(bytes) do
    if String.valid?(bytes) do
      bytes
      |> strip_bom()
      |> lines()
      |> Enum.take(80)
      |> Enum.any?(&structural_line?/1)
    else
      false
    end
  end

  def outline?(_bytes), do: false

  @doc """
  The outline as `{items, skipped}`. `skipped` counts notes with nothing
  above them. An outline of more than `max` items is refused as it is read.
  """
  def parse(text, max \\ :infinity) when is_binary(text) do
    if String.valid?(text) do
      acc = %{items: [], open: [], notes: %{}, blanks: 0, last: 0, count: 0, skipped: 0, max: max}
      acc = text |> strip_bom() |> lines() |> Enum.reduce(acc, &consume/2)

      if acc.items == [] do
        raise ArgumentError, @outline
      else
        {finish(acc), acc.skipped}
      end
    else
      raise ArgumentError, "This file is not UTF-8 text."
    end
  end

  defp consume(line, acc) do
    {depth, content} = indent(line)

    if String.trim(content) == "" do
      %{acc | blanks: acc.blanks + 1}
    else
      case classify(content) do
        {:note, text, tags} -> attach_note(acc, depth, text, tags)
        {type, text, tags} -> add_item(acc, type, text, tags, depth)
      end
    end
  end

  defp add_item(%{count: count, max: max}, _type, _text, _tags, _depth) when count >= max,
    do: raise(ArgumentError, "This outline has too many items.")

  # `open` is the items a later note could belong to, newest first: each
  # one shallower than the one before it. The new item hides the rest.
  defp add_item(acc, type, text, tags, depth) do
    acc = flush_blanks(acc, acc.last)
    id = acc.count + 1
    item = %__MODULE__{type: type, text: text, tags: tags, depth: depth}
    open = Enum.drop_while(acc.open, fn {open_depth, _id} -> open_depth >= depth end)

    %{acc | items: [{id, item} | acc.items], open: [{depth, id} | open], count: id, last: id}
  end

  defp attach_note(acc, depth, text, tags) do
    case Enum.find(acc.open, fn {open_depth, _id} -> open_depth < depth end) do
      nil -> %{acc | skipped: acc.skipped + 1, blanks: 0}
      {_depth, id} when text == "" -> add_note(acc, id, nil, tags)
      {_depth, id} -> acc |> flush_blanks(id) |> add_note(id, text, tags)
    end
  end

  # Blank lines belong with the note after them, which may be of an item
  # further up. Before a new item they go with the last note or item.
  defp flush_blanks(%{blanks: blanks} = acc, id) when blanks == 0 or id == 0,
    do: %{acc | blanks: 0}

  defp flush_blanks(acc, id),
    do: flush_blanks(add_note(%{acc | blanks: acc.blanks - 1}, id, "", []), id)

  # Lines and tags newest first, until `finish/1`.
  defp add_note(acc, id, text, tags) do
    {texts, tag_lists} = Map.get(acc.notes, id, {[], []})
    texts = if text, do: [text | texts], else: texts
    %{acc | notes: Map.put(acc.notes, id, {texts, [tags | tag_lists]}), last: id}
  end

  defp finish(acc) do
    acc.items
    |> Enum.reduce([], fn {id, item}, items ->
      {texts, tag_lists} = Map.get(acc.notes, id, {[], []})
      notes = texts |> Enum.reverse() |> Enum.join("\n") |> String.trim()
      note_tags = tag_lists |> Enum.reverse() |> Enum.concat()
      [%{item | notes: notes, note_tags: note_tags} | items]
    end)
    |> nest(-1)
    |> elem(0)
  end

  defp nest([], _min), do: {[], []}

  defp nest([%{depth: depth} = item | rest], min) when depth <= min, do: {[], [item | rest]}

  defp nest([item | rest], min) do
    {children, rest} = nest(rest, item.depth)
    {siblings, rest} = nest(rest, min)
    {[%{item | children: children} | siblings], rest}
  end

  defp classify(content) do
    case strip_escape(content) do
      {:note, text} -> note(text)
      :plain -> plain(content)
    end
  end

  defp strip_escape(<<"\\", rest::binary>>) do
    if structural?(rest), do: {:note, rest}, else: :plain
  end

  defp strip_escape(_content), do: :plain

  defp plain(content) do
    if task?(content) do
      {text, tags} = extract_tags(task_body(content))
      {:task, one_line(text), tags}
    else
      case split_project(content) do
        {:ok, name, tags} -> {:project, one_line(name), tags}
        :error -> note(content)
      end
    end
  end

  defp note(content) do
    {text, tags} = extract_tags(content)
    {:note, text |> String.trim() |> unguard(), tags}
  end

  defp structural?(content), do: task?(content) or match?({:ok, _, _}, split_project(content))

  defp structural_line?(line) do
    {_depth, content} = indent(line)
    structural?(content)
  end

  defp task?("-"), do: true
  defp task?(<<b, c, _rest::binary>>) when b in [?-, ?*, ?+] and c in [?\s, ?\t], do: true
  defp task?(_content), do: false

  defp task_body("-"), do: ""
  defp task_body(<<_bullet, _space, rest::binary>>), do: rest

  # The project colon is the last one with only tags after it, so a colon
  # in the name stays in the name and a tag before the colon stays there too.
  defp split_project(content) do
    content
    |> :binary.matches(":")
    |> Enum.reverse()
    |> Enum.find_value(fn {index, _len} ->
      name = binary_part(content, 0, index)
      suffix = binary_part(content, index + 1, byte_size(content) - index - 1)

      case tags_only(suffix) do
        {:ok, tags} -> {:ok, name, tags}
        :error -> nil
      end
    end) || :error
  end

  defp tags_only(text), do: consume_tags(String.trim_leading(text), [])

  defp consume_tags("", acc), do: {:ok, Enum.reverse(acc)}

  defp consume_tags(<<"@", rest::binary>>, acc) do
    case take_tag(rest) do
      {:ok, name, value, rest} -> consume_tags(String.trim_leading(rest), [{name, value} | acc])
      :error -> :error
    end
  end

  defp consume_tags(_text, _acc), do: :error

  # The text without the tags at its end, and every tag in it. `cut` is the
  # text before the run of tags being read, until something follows them.
  defp extract_tags(text), do: extract_tags(text, "", nil, [])

  defp extract_tags("", acc, cut, tags), do: {cut || acc, Enum.reverse(tags)}

  defp extract_tags(<<"@", rest::binary>> = text, acc, cut, tags) do
    with true <- tag_boundary?(acc),
         {:ok, name, value, after_tag} <- take_tag(rest) do
      tag = binary_part(text, 0, byte_size(text) - byte_size(after_tag))
      extract_tags(after_tag, acc <> tag, cut || acc, [{name, value} | tags])
    else
      _ -> extract_tags(rest, acc <> "@", nil, tags)
    end
  end

  defp extract_tags(<<c, rest::binary>>, acc, cut, tags) when c in [?\s, ?\t],
    do: extract_tags(rest, <<acc::binary, c>>, cut, tags)

  defp extract_tags(<<char::utf8, rest::binary>>, acc, _cut, tags),
    do: extract_tags(rest, <<acc::binary, char::utf8>>, nil, tags)

  defp tag_boundary?(""), do: true
  defp tag_boundary?(acc), do: String.ends_with?(acc, [" ", "\t"])

  defp tag_end?(""), do: true
  defp tag_end?(<<c, _rest::binary>>), do: c in [?\s, ?\t]

  # Values stay raw, backslashes included, so a comma can be split before it
  # is unescaped. Text right after a tag, as in `@Anna,`, makes it no tag.
  defp take_tag(text) do
    with {name, rest} when name != "" <- take_name(text, ""),
         {:ok, value, rest} <- optional_value(rest),
         true <- tag_end?(rest) do
      {:ok, name, value, rest}
    else
      _ -> :error
    end
  end

  defp optional_value(<<"(", rest::binary>>), do: take_value(rest, "")
  defp optional_value(rest), do: {:ok, nil, rest}

  # Letters, digits, and `-`, `.`, `_`, as TaskPaper has it, and emoji too.
  # Other punctuation and invisible characters end a name.
  defguardp is_name_char(c)
            when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c in [?-, ?., ?_] or c == 0xB7 or
                   (c >= 0xC0 and c not in 0x2000..0x200B and c not in 0x200E..0x203E and
                      c not in 0x2041..0x206F)

  defp take_name(<<char::utf8, rest::binary>>, acc) when is_name_char(char),
    do: take_name(rest, <<acc::binary, char::utf8>>)

  defp take_name(rest, acc), do: {acc, rest}

  defp take_value(<<"\\", char::utf8, rest::binary>>, acc) do
    take_value(rest, acc <> "\\" <> <<char::utf8>>)
  end

  defp take_value(<<")", rest::binary>>, acc), do: {:ok, acc, rest}
  defp take_value(<<"(", _rest::binary>>, _acc), do: :error
  defp take_value(<<char::utf8, rest::binary>>, acc), do: take_value(rest, acc <> <<char::utf8>>)
  defp take_value("", _acc), do: :error

  # How many columns a line is indented.
  defp indent(line), do: indent(line, 0)
  defp indent(<<"\t", rest::binary>>, columns), do: indent(rest, columns + @tab)
  defp indent(<<" ", rest::binary>>, columns), do: indent(rest, columns + 1)
  defp indent(rest, columns), do: {columns, rest}

  defp one_line(text) do
    text
    |> String.trim()
    |> String.replace(~r/[ \t]+/u, " ")
    |> unguard()
  end

  defp unguard(text), do: String.replace(text, @guard <> "@", "@")

  defp lines(text), do: String.split(text, ~r/\r\n|\r|\n/)
  defp strip_bom(<<"\uFEFF", rest::binary>>), do: rest
  defp strip_bom(text), do: text
end
