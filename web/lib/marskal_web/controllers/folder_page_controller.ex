defmodule MarskalWeb.FolderPageController do
  @moduledoc """
  The folder page (`assets/svelte/pages/Folders/Show.svelte`), as
  `MarskalWeb.FolderLive` shows it: the folders above, the heading, Drop
  or Activate, the folder's subfolders and projects as one outline by rank
  (ADR 0009), and the fields for a new folder and a new project in it.

  Props:

  - `folder`: name, state, and the names of the folders above. Nil once
    it is gone.
  - `rows`: what it holds, as outline rows (`MarskalWeb.Shell.NavProps.rows/1`),
    filtered by what is shown as the sidebar is.

  Both are live. Each write answers with them and the sidebar's `nav`.
  """

  use MarskalWeb, :controller

  import Inertia.Controller

  alias Marskal.ProjectFolders
  alias Marskal.ProjectFolders.ProjectFolder
  alias Marskal.ProjectNav
  alias Marskal.Projects
  alias MarskalWeb.Shell
  alias MarskalWeb.Shell.NavProps

  def show(conn, %{"id" => id}) do
    with_folder(conn, id, fn user, folder ->
      show = Shell.visibility(conn)
      channel = Shell.channel(user)

      conn
      |> assign(:page_title, folder.name)
      |> assign_prop(:current, %{nav: "folder", id: folder.id})
      |> assign_prop(
        :folder,
        inertia_live(fn -> folder_props(user, folder.id) end,
          on: ["project_folder"],
          channel: channel
        )
      )
      |> assign_prop(
        :rows,
        inertia_live(fn -> row_props(user, folder.id, show) end,
          on: ~w(project project_folder user_preferences),
          channel: channel
        )
      )
      |> render_inertia("Folders/Show")
    end)
  end

  @states %{
    "dropped" => &ProjectFolders.drop_folder/3,
    "active" => &ProjectFolders.activate_folder/3
  }

  def folder_state(conn, %{"id" => id, "state" => state}) when state in ["dropped", "active"] do
    fun = Map.fetch!(@states, state)

    with_folder(conn, id, fn user, folder ->
      conn
      |> Shell.with_origin(fn -> fun.(user, folder.id, command_id()) end)
      |> folder_answer(conn, user, folder, :message, gettext("Could not update folder."))
    end)
  end

  def folder_state(conn, _params),
    do: Shell.refuse(conn, %{message: gettext("Could not update folder.")})

  def create_folder(conn, %{"id" => id} = params) do
    with_folder(conn, id, fn user, folder ->
      attrs = %{"name" => params["name"], "parent_id" => folder.id}
      command_id = params["command_id"] || command_id()

      conn
      |> Shell.with_origin(fn -> ProjectFolders.create_folder(user, attrs, command_id) end)
      |> folder_answer(conn, user, folder, :name, gettext("Could not add folder."))
    end)
  end

  def create_project(conn, %{"id" => id} = params) do
    with_folder(conn, id, fn user, folder ->
      attrs = %{"title" => params["title"], "project_folder_id" => folder.id}
      command_id = params["command_id"] || command_id()

      conn
      |> Shell.with_origin(fn -> Projects.create_project(user, attrs, command_id) end)
      |> folder_answer(conn, user, folder, :title, gettext("Could not add project."))
    end)
  end

  # The page's fresh props after a write in `folder`, or the error under `field`.
  defp folder_answer({:ok, _}, conn, user, folder, _field, _message),
    do: json(conn, fresh(conn, user, folder.id))

  defp folder_answer({:error, _}, conn, _user, _folder, field, message),
    do: Shell.refuse(conn, %{field => message})

  defp command_id, do: Ecto.UUID.generate(version: 7)

  defp with_folder(conn, id, fun) do
    user = conn.assigns.current_scope.user

    case Ecto.UUID.cast(id) == :error || ProjectFolders.get_folder(user, id) do
      %ProjectFolder{} = folder ->
        fun.(user, folder)

      _missing ->
        if conn.method != "GET" do
          Shell.refuse(conn, %{message: gettext("That folder is not available.")})
        else
          conn
          |> put_flash(:error, gettext("That folder is not available."))
          |> MarskalWeb.UserAuth.redirect_home()
        end
    end
  end

  defp fresh(conn, user, folder_id) do
    show = Shell.visibility(conn)

    %{
      folder: folder_props(user, folder_id),
      rows: row_props(user, folder_id, show),
      nav: NavProps.build(user, show)
    }
  end

  defp folder_props(user, folder_id) do
    case ProjectFolders.get_folder(user, folder_id) do
      nil ->
        nil

      folder ->
        %{id: folder.id, name: folder.name, state: folder.state, parent_path: folder.parent_path}
    end
  end

  defp row_props(user, folder_id, show) do
    user
    |> ProjectNav.build(show)
    |> MarskalWeb.NavOutline.project_rows(folder_id)
    |> NavProps.rows()
  end
end
