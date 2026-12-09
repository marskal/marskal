defmodule MarskalWeb.NavMoves do
  @moduledoc """
  The moves the `.NavOutline` hook sends (`MarskalWeb.NavOutline`): a drop,
  and the indent, outdent, and sibling keys, for folders, projects, and
  tags. Every signed-in page has the sidebar, so `MarskalWeb.Inspector`
  attaches this to all of them. A move goes through its context, and the
  change broadcast rebuilds the sidebar and the page's list.
  """

  use Gettext, backend: MarskalWeb.Gettext

  import Phoenix.LiveView, only: [attach_hook: 4, put_flash: 3]

  alias Marskal.ProjectOutline
  alias Marskal.Tags

  @types %{"folder" => :folder, "project" => :project}

  @move_events ~w(nav-indent nav-outdent nav-up nav-down)

  # Nothing to indent under, out of, or past: the key does nothing.
  @no_ops [:first, :last, :top_level, :not_a_folder]

  def attach(socket), do: attach_hook(socket, :nav_moves, :handle_event, &handle_event/3)

  @doc """
  An indent, outdent, or sibling key (`move` is `"indent"`, `"outdent"`,
  `"up"`, or `"down"`) on a folder, project, or tag. The Inertia sidebar
  (`MarskalWeb.Shell.NavController`) makes the same moves.
  """
  def move(user, move, "tag", id, opts), do: move_tag(move, user, id, command_id(), opts)

  def move(user, move, type, id, opts) when is_map_key(@types, type),
    do: move_item(move, user, {@types[type], id}, command_id(), opts)

  def move(_user, _move, _type, _id, _opts), do: {:error, :unknown_type}

  @doc "A drop: under `parent_id`, right after `after_id` (either may be nil)."
  def place(user, %{"type" => type, "id" => id} = params) when is_binary(id) do
    parent_id = params["parent_id"]

    case {type, params["after_type"]} do
      {"tag", after_type} when after_type in ["tag", nil] ->
        Tags.place_tag(user, id, parent_id, params["after_id"], command_id())

      {type, after_type}
      when is_map_key(@types, type) and (is_map_key(@types, after_type) or is_nil(after_type)) ->
        sibling = after_type && {@types[after_type], params["after_id"]}
        ProjectOutline.place(user, {@types[type], id}, parent_id, sibling, command_id())

      _ ->
        {:error, :unknown_type}
    end
  end

  def place(_user, _params), do: {:error, :unknown_type}

  @doc "Whether a move's error is a key with nowhere to go, which does nothing."
  def no_op?(reason), do: reason in @no_ops

  defp handle_event("nav-" <> move = event, %{"type" => type, "id" => id}, socket)
       when event in @move_events and is_binary(id) do
    user = socket.assigns.current_scope.user
    result = move(user, move, type, id, show: socket.assigns.visibility)
    {:halt, report(socket, result)}
  end

  defp handle_event("nav-place", %{"id" => id} = params, socket) when is_binary(id) do
    {:halt, report(socket, place(socket.assigns.current_scope.user, params))}
  end

  defp handle_event(_event, _params, socket), do: {:cont, socket}

  defp move_item("indent", user, item, command_id, opts),
    do: ProjectOutline.indent(user, item, command_id, opts)

  defp move_item("outdent", user, item, command_id, opts),
    do: ProjectOutline.outdent(user, item, command_id, opts)

  defp move_item("up", user, item, command_id, opts),
    do: ProjectOutline.move_up(user, item, command_id, opts)

  defp move_item("down", user, item, command_id, opts),
    do: ProjectOutline.move_down(user, item, command_id, opts)

  defp move_tag("indent", user, id, command_id, opts),
    do: Tags.indent_tag(user, id, command_id, opts)

  defp move_tag("outdent", user, id, command_id, _opts),
    do: Tags.outdent_tag(user, id, command_id)

  defp move_tag("up", user, id, command_id, opts),
    do: Tags.move_tag_up(user, id, command_id, opts)

  defp move_tag("down", user, id, command_id, opts),
    do: Tags.move_tag_down(user, id, command_id, opts)

  defp report(socket, {:ok, _record}), do: socket
  defp report(socket, {:error, reason}) when reason in @no_ops, do: socket

  defp report(socket, {:error, %Ecto.Changeset{errors: errors}}) do
    if Keyword.has_key?(errors, :name),
      do: put_flash(socket, :error, gettext("A tag with that name is already there.")),
      else: failed(socket)
  end

  defp report(socket, {:error, _reason}), do: failed(socket)

  defp failed(socket), do: put_flash(socket, :error, gettext("Could not move that there."))

  defp command_id, do: Ecto.UUID.generate(version: 7)
end
