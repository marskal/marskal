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
  alias Marskal.Tags
  alias MarskalWeb.NavMoves
  alias MarskalWeb.Shell
  alias MarskalWeb.Shell.NavProps

  @moves ~w(indent outdent up down)

  @doc "The indent, outdent, and sibling keys: `move` names which."
  def move(conn, %{"move" => move, "type" => type, "id" => id})
      when move in @moves and is_binary(id) do
    user = conn.assigns.current_scope.user
    opts = [show: Shell.visibility(conn)]
    report(conn, Shell.with_origin(conn, fn -> NavMoves.move(user, move, type, id, opts) end))
  end

  def move(conn, _params), do: report(conn, {:error, :bad_request})

  @doc "A drop: under `parent_id`, right after `after_id` (either may be nil)."
  def place(conn, %{"id" => id} = params) when is_binary(id) do
    user = conn.assigns.current_scope.user
    report(conn, Shell.with_origin(conn, fn -> NavMoves.place(user, params) end))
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

  defp report(conn, {:ok, _record}), do: json(conn, %{nav: nav(conn)})

  defp report(conn, {:error, %Ecto.Changeset{errors: errors}}) do
    if Keyword.has_key?(errors, :name),
      do: Shell.refuse(conn, %{move: gettext("A tag with that name is already there.")}),
      else: failed(conn)
  end

  defp report(conn, {:error, reason}) do
    if NavMoves.no_op?(reason), do: json(conn, %{nav: nav(conn)}), else: failed(conn)
  end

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
