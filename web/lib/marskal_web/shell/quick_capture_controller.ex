defmodule MarskalWeb.Shell.QuickCaptureController do
  @moduledoc """
  Quick capture (`assets/svelte/shell/QuickCapture.svelte`): adds a task
  to the inbox from any page, and answers the sidebar's props, so its
  inbox count shows the new task.
  """

  use MarskalWeb, :controller

  alias Marskal.Tasks
  alias MarskalWeb.Shell
  alias MarskalWeb.Shell.NavProps

  # The form names its command, as the LiveView form did, so an add sent
  # twice is one command (ADR 0014); the next form gets a new one.
  def create(conn, %{"title" => title, "command_id" => command_id})
      when is_binary(title) and is_binary(command_id) do
    user = conn.assigns.current_scope.user

    conn
    |> Shell.with_origin(fn -> Tasks.create_task(user, %{"title" => title}, command_id) end)
    |> case do
      {:ok, _task} ->
        json(conn, %{nav: NavProps.build(user, Shell.visibility(conn))})

      {:error, %Ecto.Changeset{} = changeset} ->
        Shell.refuse(conn, Inertia.Errors.to_errors(changeset))

      {:error, _reason} ->
        Shell.refuse(conn, %{base: gettext("Could not add task.")})
    end
  end
end
