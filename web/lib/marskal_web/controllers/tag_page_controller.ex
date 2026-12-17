defmodule MarskalWeb.TagPageController do
  @moduledoc """
  The tag page (`assets/svelte/pages/Tags/Show.svelte`): the
  ancestors, the heading, the state note and actions, the outline of
  tasks (the tag's own, then one group per child tag, ADR 0005), the add
  field, and the tags inside with their add field.

  Props:

  - `tag`: the tag, its ancestors, its state and the state it has from
    above, and the tags inside it as outline rows
    (`MarskalWeb.Shell.NavProps.tag_rows/3`). Nil once it is gone.
  - `tasks`: every task the outline shows, once each, in outline order
    (`MarskalWeb.TaskProps`, flat). Each row's `groups` names the tags in
    the outline it shows under, the root's own included; a task shows
    under every one it carries. The page groups them by the tag rows.

  On a board (ADR 0044), `tasks` are instead the cards and what they
  hold, in board order, each card's `section_id` its placement's;
  `sections` are the board's, and `done` its Done column
  (`MarskalWeb.BoardProps`). A list has neither.

  All are live. Task writes go through `MarskalWeb.TaskWrites`; a new
  task goes to No project, already tagged. On a board, a new card is
  placed where it was added, and a move writes its placement.
  """

  use MarskalWeb, :controller

  import Inertia.Controller

  alias Marskal.Perspectives
  alias Marskal.Tags
  alias Marskal.Tags.Tag
  alias Marskal.Tags.Tree
  alias Marskal.Tasks
  alias MarskalWeb.Shell
  alias MarskalWeb.Shell.NavProps
  alias MarskalWeb.TaskWrites

  @task_events ~w(task project tag recurrence_series user_preferences perspective
                   perspective_section perspective_placement)

  def show(conn, %{"id" => id}) do
    with_tag(conn, id, fn user, tag ->
      show = Shell.visibility(conn)
      channel = Shell.channel(user)

      conn
      |> Shell.page_title(Enum.join(Tag.path(tag), " › "))
      |> assign_prop(:current, %{nav: "tag", id: tag.id})
      |> assign_prop(
        :tag,
        inertia_live(fn -> tag_props(user, tag.id, show) end,
          on: ["tag", "perspective"],
          channel: channel
        )
      )
      |> assign_prop(
        :tasks,
        inertia_live(fn -> task_props(user, tag.id, show) end, on: @task_events, channel: channel)
      )
      |> assign_prop(
        :sections,
        inertia_live(fn -> section_props(user, tag.id) end,
          on: ["tag", "perspective", "perspective_section"],
          channel: channel
        )
      )
      |> assign_prop(
        :done,
        inertia_live(fn -> done_props(user, tag.id, show) end, on: @task_events, channel: channel)
      )
      |> render_inertia("Tags/Show")
    end)
  end

  # --- Task writes (MarskalWeb.TaskWrites), answered with fresh props ---

  # Not to the inbox: it goes to No project, already tagged. On a board, a
  # new card is placed where it was added: after or before a card, or last
  # in a section. From the backlog's add field it needs no placement, as
  # the newest card there.
  def create_task(conn, %{"id" => id} = params) do
    with_tag(conn, id, fn user, tag ->
      insert =
        case board(user, tag) do
          nil -> &Tags.create_tagged_task(&1, tag.id, &2, &3)
          perspective -> &create_card(&1, tag, perspective, &2, &3)
        end

      TaskWrites.create(conn, params, %{}, fn -> fresh(conn, user, tag.id) end, insert: insert)
    end)
  end

  defp create_card(user, tag, _perspective, %{"parent_id" => _} = attrs, command_id),
    do: Tags.create_tagged_task(user, tag.id, attrs, command_id)

  defp create_card(user, tag, perspective, attrs, command_id) do
    {place, attrs} = Map.split(attrs, ~w(after_id before_id section_id))

    with {:ok, task} <- Tags.create_tagged_task(user, tag.id, attrs, command_id) do
      case card_position(place) do
        nil ->
          :ok

        at ->
          # Its own command, named after the add's, so a replay names it too.
          Perspectives.move_card(
            user,
            perspective.id,
            task.id,
            place["section_id"],
            at,
            Marskal.Uuid.v5(command_id, "perspective_placement|#{task.id}")
          )
      end

      {:ok, task}
    end
  end

  defp card_position(%{"after_id" => id}), do: anchored(:after, id)
  defp card_position(%{"before_id" => id}), do: anchored(:before, id)
  defp card_position(%{"section_id" => id}) when is_binary(id), do: :last
  defp card_position(_place), do: nil

  defp anchored(side, id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> {side, id}
      :error -> nil
    end
  end

  def task_state(conn, %{"id" => id, "task_id" => task_id, "state" => state}) do
    with_tag(conn, id, fn user, tag ->
      TaskWrites.state(conn, task_id, state, fn -> fresh(conn, user, tag.id) end)
    end)
  end

  def task_flag(conn, %{"id" => id, "task_id" => task_id, "flagged" => flagged}) do
    with_tag(conn, id, fn user, tag ->
      TaskWrites.flag(conn, task_id, flagged, fn -> fresh(conn, user, tag.id) end)
    end)
  end

  # A card moved on the board: its placement, after `after_id` in
  # `section_id` (nil: the backlog). `state: "to_do"` reopens a Done card
  # dropped on a column first, as its own command, so each change reaches
  # the pages that listen for it.
  def place_task(conn, %{"id" => id, "task_id" => task_id} = params) do
    with_board(conn, id, &place_card(conn, &1, &2, &3, task_id, params))
  end

  defp place_card(conn, user, tag, perspective, task_id, params) do
    case Shell.with_origin(conn, fn -> move(user, perspective, task_id, params) end) do
      {:ok, _} -> json(conn, fresh(conn, user, tag.id))
      _ -> Shell.refuse(conn, %{message: gettext("Could not move that task there.")})
    end
  end

  defp move(user, perspective, task_id, params) do
    with {:ok, task_id} <- Ecto.UUID.cast(task_id),
         {:ok, section_id} <- cast_blank(params["section_id"]),
         {:ok, after_id} <- cast_blank(params["after_id"]),
         :ok <- reopen(user, task_id, params["state"]) do
      Perspectives.move_card(user, perspective.id, task_id, section_id, after_id, command_id())
    end
  end

  defp reopen(user, task_id, "to_do") do
    case Tasks.update_task(user, task_id, %{state: :to_do}, command_id()) do
      {:ok, _task} -> :ok
      error -> error
    end
  end

  defp reopen(_user, _task_id, _state), do: :ok

  defp blank_nil(""), do: nil
  defp blank_nil(value), do: value

  defp cast_blank(value) when value in [nil, ""], do: {:ok, nil}
  defp cast_blank(value), do: Ecto.UUID.cast(value)

  # --- Layout and sections (ADR 0044) ---

  # The first switch to Board makes the tag's perspective.
  def layout(conn, %{"id" => id, "layout" => layout}) when layout in ~w(list board) do
    with_tag(conn, id, fn user, tag ->
      board_write(conn, user, tag, gettext("Could not update tag."), fn command_id ->
        Perspectives.set_tag_layout(user, tag.id, layout, command_id)
      end)
    end)
  end

  def layout(conn, _params),
    do: Shell.refuse(conn, %{message: gettext("Could not update tag.")})

  def create_section(conn, %{"id" => id} = params) do
    with_board(conn, id, fn user, tag, perspective ->
      attrs =
        %{
          "id" => params["section_id"],
          "name" => params["name"],
          "perspective_id" => perspective.id
        }
        |> Map.reject(fn {_key, value} -> is_nil(value) end)

      command_id = params["command_id"] || command_id()

      board_write(conn, user, tag, gettext("Could not add the section."), fn _ ->
        Perspectives.create_section(user, attrs, command_id, unique_name: true)
      end)
    end)
  end

  def rename_section(conn, %{"id" => id, "section_id" => section_id, "name" => name}) do
    with_section(conn, id, section_id, fn user, tag, section ->
      board_write(conn, user, tag, gettext("Could not rename the section."), fn command_id ->
        Perspectives.update_section(user, section.id, %{name: name}, command_id,
          unique_name: true
        )
      end)
    end)
  end

  def move_section(conn, %{"id" => id, "section_id" => section_id} = params) do
    with_section(conn, id, section_id, fn user, tag, section ->
      board_write(conn, user, tag, gettext("Could not move the section."), fn command_id ->
        Perspectives.move_section(user, section.id, blank_nil(params["after_id"]), command_id)
      end)
    end)
  end

  def delete_section(conn, %{"id" => id, "section_id" => section_id}) do
    with_section(conn, id, section_id, fn user, tag, section ->
      board_write(conn, user, tag, gettext("Could not remove the section."), fn command_id ->
        Perspectives.delete_section(user, section.id, command_id)
      end)
    end)
  end

  # The tag drawn as a board: its perspective, while it has one.
  defp board(user, tag) do
    case Perspectives.tag_perspective(user, tag) do
      %{layout: "board"} = perspective -> perspective
      _list -> nil
    end
  end

  defp with_board(conn, id, fun) do
    with_tag(conn, id, fn user, tag ->
      case Perspectives.tag_perspective(user, tag) do
        nil -> Shell.refuse(conn, %{message: gettext("This tag is not drawn as a board.")})
        perspective -> fun.(user, tag, perspective)
      end
    end)
  end

  defp with_section(conn, id, section_id, fun) do
    with_board(conn, id, fn user, tag, perspective ->
      case Ecto.UUID.cast(section_id) == :error || Perspectives.get_section(user, section_id) do
        %{perspective_id: perspective_id} = section when perspective_id == perspective.id ->
          fun.(user, tag, section)

        _missing ->
          Shell.refuse(conn, %{message: gettext("That section is not available.")})
      end
    end)
  end

  # A write to the board or its sections, answered with the page's fresh
  # props. A refused name says why, in the form's own words.
  defp board_write(conn, user, tag, failure, fun) do
    case Shell.with_origin(conn, fn -> fun.(command_id()) end) do
      {:ok, _} ->
        json(conn, fresh(conn, user, tag.id))

      {:error, :too_many_sections} ->
        Shell.refuse(conn, %{
          message: gettext("This board already has as many sections as it can.")
        })

      {:error, %Ecto.Changeset{errors: [{:name, _} | _]} = changeset} ->
        %{name: message} = Inertia.Errors.to_errors(changeset)
        Shell.refuse(conn, %{message: message})

      {:error, _} ->
        Shell.refuse(conn, %{message: failure})
    end
  end

  # --- Tag writes ---

  def tag_state(conn, %{"id" => id, "state" => state})
      when state in ["active", "on_hold", "dropped"] do
    with_tag(conn, id, fn user, tag ->
      conn
      |> Shell.with_origin(fn -> Tags.set_tag_state(user, tag.id, state, command_id()) end)
      |> tag_answer(conn, user, tag, :message, gettext("Could not update tag."))
    end)
  end

  def tag_state(conn, _params),
    do: Shell.refuse(conn, %{message: gettext("Could not update tag.")})

  def create_tag(conn, %{"id" => id} = params) do
    with_tag(conn, id, fn user, tag ->
      attrs = %{"name" => params["name"], "parent_id" => tag.id}
      command_id = params["command_id"] || command_id()

      conn
      |> Shell.with_origin(fn -> Tags.create_tag(user, attrs, command_id) end)
      |> tag_answer(conn, user, tag, :name, gettext("Could not add tag."))
    end)
  end

  # The page's fresh props after a write to `tag`, or the error under `field`.
  defp tag_answer({:ok, _}, conn, user, tag, _field, _message),
    do: json(conn, fresh(conn, user, tag.id))

  defp tag_answer({:error, %Ecto.Changeset{}}, conn, _user, _tag, :name, _message),
    do: Shell.refuse(conn, %{name: gettext("A tag with that name is already here.")})

  defp tag_answer({:error, _}, conn, _user, _tag, field, message),
    do: Shell.refuse(conn, %{field => message})

  defp command_id, do: Ecto.UUID.generate(version: 7)

  defp with_tag(conn, id, fun) do
    user = conn.assigns.current_scope.user

    case Ecto.UUID.cast(id) == :error || Tags.get_tag(user, id) do
      %Tag{} = tag ->
        fun.(user, tag)

      _missing ->
        if conn.method != "GET" do
          Shell.refuse(conn, %{message: gettext("That tag is not available.")})
        else
          missing_tag(conn)
        end
    end
  end

  # A page open on the tag sees it go on a live reload: deleted or merged
  # away elsewhere.
  defp missing_tag(conn) do
    if Shell.reload?(conn),
      do: Shell.leave(conn, :info, gettext("That tag was deleted.")),
      else: Shell.leave(conn, :error, gettext("That tag is not available."))
  end

  # What a write answers with: the props it may have changed. The sidebar
  # too: the tag's state and the tags inside show there, and a task in the
  # inbox counts beside Inbox.
  defp fresh(conn, user, tag_id) do
    show = Shell.visibility(conn)

    %{
      tag: tag_props(user, tag_id, show),
      tasks: task_props(user, tag_id, show),
      sections: section_props(user, tag_id),
      done: done_props(user, tag_id, show),
      nav: NavProps.build(user, show)
    }
  end

  # The tag as the page shows it; nil once it is gone (or merged away).
  defp tag_props(user, tag_id, show) do
    tree = Tags.tree(user)

    case Tree.get(tree, tag_id) do
      nil ->
        nil

      tag ->
        %{
          id: tag.id,
          name: tag.name,
          path: Tag.path(tag),
          state: tag.state,
          # Its own, or dropped from a tag above (ADR 0005).
          tree_state: Tree.state(tree, tag.id) || tag.state,
          layout: if(board_of(user, tag.id), do: "board", else: "list"),
          ancestors: for(a <- ancestors(tree, tag), do: %{id: a.id, name: a.name}),
          children: tag_rows(tree, tag, show)
        }
    end
  end

  # The tags below this one, as the sidebar shows them; all of them when
  # this tag itself is hidden.
  defp tag_rows(tree, tag, show) do
    include? =
      if Tags.shown?(tree, tag.id, show),
        do: &Tags.shown?(tree, &1.id, show),
        else: fn _tag -> true end

    NavProps.tag_rows(tree, tag.id, include?)
  end

  defp ancestors(tree, tag, above \\ []) do
    case tag.parent_id && Tree.get(tree, tag.parent_id) do
      nil -> above
      parent -> ancestors(tree, parent, [parent | above])
    end
  end

  # The board's cards and what they hold, in board order, each card in its
  # placement's section; or else the outline's tasks.
  defp task_props(user, tag_id, show) do
    case board_of(user, tag_id) do
      nil -> outline_props(user, tag_id, show)
      perspective -> card_props(user, perspective, show)
    end
  end

  defp card_props(user, perspective, show) do
    %{cards: cards, below: below, placements: placements} =
      Perspectives.board(user, perspective, show)

    user
    |> MarskalWeb.TaskProps.rows(cards ++ below, :nested)
    |> Enum.map(&Map.put(&1, :section_id, section_of(placements, &1.id)))
  end

  defp section_of(placements, task_id) do
    case placements[task_id] do
      %{section_id: section_id} -> section_id
      nil -> nil
    end
  end

  defp section_props(user, tag_id) do
    case board_of(user, tag_id) do
      nil ->
        []

      perspective ->
        for s <- Perspectives.list_sections(perspective), do: %{id: s.id, name: s.name}
    end
  end

  # The board's Done column (`MarskalWeb.BoardProps`); a list has none.
  defp done_props(user, tag_id, show) do
    case board_of(user, tag_id) do
      nil ->
        []

      perspective ->
        show_done = Enum.uniq([:done | show])
        %{cards: cards, below: below} = Perspectives.board(user, perspective, show_done)
        MarskalWeb.BoardProps.done(user, cards, cards ++ below, show)
    end
  end

  defp board_of(user, tag_id) do
    case Tags.get_tag(user, tag_id) do
      nil -> nil
      tag -> board(user, tag)
    end
  end

  # The outline's tasks, once each, oldest first as each group lists them,
  # each with the groups it shows under.
  defp outline_props(user, tag_id, show) do
    case Tags.outline(user, tag_id, show: show) do
      nil ->
        []

      %{root: root} ->
        placed = placements(root)

        tasks =
          placed
          |> Enum.map(&elem(&1, 0))
          |> Enum.uniq_by(& &1.id)
          |> Enum.sort_by(&{DateTime.to_unix(&1.inserted_at, :microsecond), &1.id})

        groups = Enum.group_by(placed, &elem(&1, 0).id, &elem(&1, 1))

        user
        |> MarskalWeb.TaskProps.rows(tasks, :flat)
        |> Enum.map(&Map.put(&1, :groups, groups[&1.id]))
    end
  end

  # Each task with the tag it shows under, depth first: a tag's own tasks,
  # then its children's.
  defp placements(node) do
    Enum.map(node.tasks, &{&1, node.tag.id}) ++ Enum.flat_map(node.children, &placements/1)
  end
end
