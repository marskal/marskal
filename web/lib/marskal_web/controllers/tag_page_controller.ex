defmodule MarskalWeb.TagPageController do
  @moduledoc """
  The tag page (`assets/svelte/pages/Tags/Show.svelte`), as
  `MarskalWeb.TagLive` shows it: the ancestors, the heading, the state
  note and actions, the outline of tasks (the tag's own, then one group
  per child tag, ADR 0005), the add field, and the tags inside with their
  add field.

  Props:

  - `tag`: the tag, its ancestors, its state and the state it has from
    above, and the tags inside it as outline rows
    (`MarskalWeb.Shell.NavProps.rows/1`). Nil once it is gone.
  - `tasks`: every task the outline shows, once each, in outline order
    (`MarskalWeb.TaskProps`, flat). Each row's `groups` names the tags in
    the outline it shows under, the root's own included; a task shows
    under every one it carries. The page groups them by the tag rows.

  Both are live. Task writes go through `MarskalWeb.TaskWrites`; a new
  task goes to No project, already tagged.
  """

  use MarskalWeb, :controller

  import Inertia.Controller

  alias Marskal.Tags
  alias Marskal.Tags.Tag
  alias Marskal.Tags.Tree
  alias MarskalWeb.Shell
  alias MarskalWeb.Shell.NavProps
  alias MarskalWeb.TaskWrites

  @task_events ~w(task project tag recurrence_series user_preferences)

  def show(conn, %{"id" => id}) do
    with_tag(conn, id, fn user, tag ->
      show = Shell.visibility(conn)
      channel = Shell.channel(user)

      conn
      |> Shell.page_title(MarskalWeb.TagComponents.path_text(tag))
      |> assign_prop(:current, %{nav: "tag", id: tag.id})
      |> assign_prop(
        :tag,
        inertia_live(fn -> tag_props(user, tag.id, show) end, on: ["tag"], channel: channel)
      )
      |> assign_prop(
        :tasks,
        inertia_live(fn -> task_props(user, tag.id, show) end, on: @task_events, channel: channel)
      )
      |> render_inertia("Tags/Show")
    end)
  end

  # --- Task writes (MarskalWeb.TaskWrites), answered with fresh props ---

  # Not to the inbox: it goes to No project, already tagged.
  def create_task(conn, %{"id" => id} = params) do
    with_tag(conn, id, fn user, tag ->
      insert = &Tags.create_tagged_task(&1, tag.id, &2, &3)
      TaskWrites.create(conn, params, %{}, fn -> fresh(conn, user, tag.id) end, insert: insert)
    end)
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
  # away elsewhere (MarskalWeb.TagLive says the same).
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
          ancestors: for(a <- ancestors(tree, tag), do: %{id: a.id, name: a.name}),
          children: NavProps.rows(tag_rows(tree, tag, show))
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

    MarskalWeb.NavOutline.tag_rows(tree, tag.id, include?)
  end

  defp ancestors(tree, tag, above \\ []) do
    case tag.parent_id && Tree.get(tree, tag.parent_id) do
      nil -> above
      parent -> ancestors(tree, parent, [parent | above])
    end
  end

  # The outline's tasks, once each, oldest first as each group lists them,
  # each with the groups it shows under.
  defp task_props(user, tag_id, show) do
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
