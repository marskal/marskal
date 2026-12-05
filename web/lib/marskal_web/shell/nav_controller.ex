defmodule MarskalWeb.Shell.NavController do
  @moduledoc """
  The sidebar's writes (`assets/svelte/shell/Sidebar.svelte`): the outline
  moves `MarskalWeb.NavMoves` makes for the LiveView sidebar (a drop, and
  the indent, outdent, and sibling keys), and a new folder or tag. Each
  answers with the fresh `nav` prop (`MarskalWeb.Shell.NavProps`).

  A move with nowhere to go (indent the first, move the last down) is no
  change: it answers the same `nav`, as the LiveView sidebar ignores it.
  """

  use MarskalWeb, :controller

  alias Marskal.ProjectFolders
  alias Marskal.ProjectOutline
  alias Marskal.Tags
  alias MarskalWeb.Shell
  alias MarskalWeb.Shell.NavProps

  @types %{"folder" => :folder, "project" => :project}

  # Nothing to indent under, out of, or past: the key does nothing.
  @no_ops [:first, :last, :top_level, :not_a_folder]

  @moves ~w(indent outdent up down)

  @doc "The indent, outdent, and sibling keys: `move` names which."
  def move(conn, %{"move" => move, "type" => type, "id" => id})
      when move in @moves and is_binary(id) do
    user = conn.assigns.current_scope.user
    opts = [show: Shell.visibility(conn)]

    result =
      Shell.with_origin(conn, fn ->
        case type do
          "tag" -> move_tag(move, user, id, command_id(), opts)
          type when is_map_key(@types, type) -> move_item(move, user, {@types[type], id}, opts)
          _ -> {:error, :unknown_type}
        end
      end)

    report(conn, result)
  end

  def move(conn, _params), do: report(conn, {:error, :bad_request})

  @doc "A drop: under `parent_id`, right after `after_id` (either may be nil)."
  def place(conn, %{"type" => type, "id" => id} = params) when is_binary(id) do
    user = conn.assigns.current_scope.user
    parent_id = params["parent_id"]

    result =
      Shell.with_origin(conn, fn ->
        case {type, params["after_type"]} do
          {"tag", after_type} when after_type in ["tag", nil] ->
            Tags.place_tag(user, id, parent_id, params["after_id"], command_id())

          {type, after_type}
          when is_map_key(@types, type) and
                 (is_map_key(@types, after_type) or is_nil(after_type)) ->
            sibling = after_type && {@types[after_type], params["after_id"]}
            ProjectOutline.place(user, {@types[type], id}, parent_id, sibling, command_id())

          _ ->
            {:error, :unknown_type}
        end
      end)

    report(conn, result)
  end

  def place(conn, _params), do: report(conn, {:error, :bad_request})

  @doc "A new folder at the top. The answer names it, for the client to open."
  def create_folder(conn, params) do
    user = conn.assigns.current_scope.user

    case Shell.with_origin(conn, fn ->
           ProjectFolders.create_folder(user, %{"name" => params["name"]}, command_id())
         end) do
      {:ok, folder} ->
        json(conn, %{nav: nav(conn), created: %{type: "folder", id: folder.id}})

      {:error, _} ->
        Shell.refuse(conn, %{name: gettext("Could not add folder.")})
    end
  end

  @doc "A new tag at the top. The answer names it, for the client to open."
  def create_tag(conn, params) do
    user = conn.assigns.current_scope.user

    case Shell.with_origin(conn, fn ->
           Tags.create_tag(user, %{"name" => params["name"]}, command_id())
         end) do
      {:ok, tag} ->
        json(conn, %{nav: nav(conn), created: %{type: "tag", id: tag.id}})

      {:error, %Ecto.Changeset{} = changeset} ->
        Shell.refuse(conn, %{
          name: gettext("Could not add tag: %{reason}.", reason: name_error(changeset))
        })

      {:error, _} ->
        Shell.refuse(conn, %{name: gettext("Could not add tag.")})
    end
  end

  defp move_item("indent", user, item, opts),
    do: ProjectOutline.indent(user, item, command_id(), opts)

  defp move_item("outdent", user, item, opts),
    do: ProjectOutline.outdent(user, item, command_id(), opts)

  defp move_item("up", user, item, opts),
    do: ProjectOutline.move_up(user, item, command_id(), opts)

  defp move_item("down", user, item, opts),
    do: ProjectOutline.move_down(user, item, command_id(), opts)

  defp move_tag("indent", user, id, command_id, opts),
    do: Tags.indent_tag(user, id, command_id, opts)

  defp move_tag("outdent", user, id, command_id, _opts),
    do: Tags.outdent_tag(user, id, command_id)

  defp move_tag("up", user, id, command_id, opts),
    do: Tags.move_tag_up(user, id, command_id, opts)

  defp move_tag("down", user, id, command_id, opts),
    do: Tags.move_tag_down(user, id, command_id, opts)

  defp report(conn, {:ok, _record}), do: json(conn, %{nav: nav(conn)})
  defp report(conn, {:error, reason}) when reason in @no_ops, do: json(conn, %{nav: nav(conn)})

  defp report(conn, {:error, %Ecto.Changeset{errors: errors}}) do
    if Keyword.has_key?(errors, :name),
      do: Shell.refuse(conn, %{move: gettext("A tag with that name is already there.")}),
      else: failed(conn)
  end

  defp report(conn, {:error, _reason}), do: failed(conn)

  defp failed(conn), do: Shell.refuse(conn, %{move: gettext("Could not move that there.")})

  defp nav(conn), do: NavProps.build(conn.assigns.current_scope.user, Shell.visibility(conn))

  defp name_error(changeset) do
    case changeset.errors do
      [{field, error} | _] -> "#{field} #{MarskalWeb.CoreComponents.translate_error(error)}"
      [] -> "invalid"
    end
  end

  defp command_id, do: Ecto.UUID.generate(version: 7)
end
