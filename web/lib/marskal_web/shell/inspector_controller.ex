defmodule MarskalWeb.Shell.InspectorController do
  @moduledoc """
  The inspector's JSON endpoints (ADR 0043): the writes
  `MarskalWeb.InspectorPanel` makes as LiveView events, through the same
  context functions, each answering with the fresh `inspector` (and `nav`,
  which a write here may change). The repeat panel has its own
  (`MarskalWeb.Shell.RepeatController`).

  Also the reads the inspector makes as the user types, which need the
  server's rules: tag and location suggestions, what a typed date reads
  as, and the calendar's months.

  Each save is one command carrying only the fields the client sends, so a
  field saved twice changes nothing the second time.
  """

  use MarskalWeb, :controller

  alias Marskal.ProjectFolders
  alias Marskal.ProjectFolders.ProjectFolder
  alias Marskal.Projects
  alias Marskal.Projects.Project
  alias Marskal.Tags
  alias Marskal.Tags.Tag
  alias Marskal.Tasks
  alias Marskal.Tasks.Task
  alias MarskalWeb.DateFields
  alias MarskalWeb.ReviewIntervals
  alias MarskalWeb.Shell
  alias MarskalWeb.Shell.InspectorProps

  @types %{"task" => :task, "project" => :project, "folder" => :folder, "tag" => :tag}
  @date_keys ~w(defer planned due)

  ## Fields

  def update(conn, %{"type" => type, "id" => id} = params) do
    with_record(conn, type, id, fn user, record ->
      case attrs(record, params) do
        attrs when attrs == %{} -> answer(conn, user, record)
        attrs -> save(conn, user, record, &update_record(record, &1, &2, attrs, &3))
      end
    end)
  end

  defp attrs(%Task{}, params) do
    params
    |> Map.take(~w(title notes url flagged state deferred_indefinitely))
    |> drop_blank("title")
    |> undefer()
  end

  defp attrs(%Project{}, params) do
    params
    |> Map.take(~w(title notes url flagged state project_folder_id deferred_indefinitely))
    |> blank_to_nil("project_folder_id")
    |> drop_blank("title")
    |> undefer()
  end

  defp attrs(%ProjectFolder{}, params) do
    params
    |> Map.take(~w(name parent_id state))
    |> blank_to_nil("parent_id")
    |> drop_blank("name")
  end

  defp attrs(%Tag{}, params) do
    params
    |> Map.take(~w(name parent_id state))
    |> blank_to_nil("parent_id")
    |> drop_blank("name")
  end

  # A cleared name is an edit in progress, not a rename to nothing.
  defp drop_blank(attrs, key) do
    case attrs do
      %{^key => value} when is_binary(value) ->
        if String.trim(value) == "", do: Map.delete(attrs, key), else: attrs

      %{^key => nil} ->
        Map.delete(attrs, key)

      _ ->
        attrs
    end
  end

  defp blank_to_nil(attrs, key) do
    case attrs do
      %{^key => ""} -> Map.put(attrs, key, nil)
      _ -> attrs
    end
  end

  # Turning indefinite defer off leaves no defer, as the LiveView form did:
  # its Defer field was not there to post.
  defp undefer(%{"deferred_indefinitely" => off} = attrs) when off in [false, "false"],
    do: Map.put(attrs, "defer_until", nil)

  defp undefer(attrs), do: attrs

  defp update_record(%Task{}, user, id, attrs, command),
    do: Tasks.update_task(user, id, attrs, command)

  defp update_record(%Project{}, user, id, attrs, command),
    do: Projects.update_project(user, id, attrs, command)

  defp update_record(%ProjectFolder{}, user, id, attrs, command),
    do: ProjectFolders.update_folder(user, id, attrs, command)

  defp update_record(%Tag{}, user, id, attrs, command),
    do: Tags.update_tag(user, id, attrs, command)

  def delete(conn, %{"type" => type, "id" => id}) do
    with_record(conn, type, id, fn user, record ->
      command = Ecto.UUID.generate(version: 7)

      {result, message} =
        case record do
          %Task{} ->
            {Tasks.delete_task(user, record.id, command), gettext("Could not delete.")}

          %Project{} ->
            {Projects.delete_project(user, record.id, command), gettext("Could not delete.")}

          %Tag{} ->
            {Tags.delete_tag(user, record.id, command), gettext("Could not delete the tag.")}

          %ProjectFolder{} ->
            {{:error, :not_deletable}, gettext("Could not delete.")}
        end

      case result do
        {:ok, _} -> json(conn, %{inspector: nil, nav: nav(conn, user)})
        {:error, _} -> Shell.refuse(conn, %{message: message})
      end
    end)
  end

  ## New task (ADR 0031)

  @doc """
  The inspector for a new task not saved yet, from where the list files it:
  `project_id`, `inbox`, `parent_id`, and `tag_ids`. A read; the list saves
  the task, and the inspector then shows the saved one.
  """
  def draft(conn, params) do
    json(conn, %{draft: InspectorProps.draft(conn.assigns.current_scope.user, params)})
  end

  ## Location (ADR 0017)

  def locations(conn, %{"id" => id} = params) do
    with_record(conn, "task", id, fn user, task ->
      json(conn, %{results: InspectorProps.locations(user, task, params["query"] || "")})
    end)
  end

  def move(conn, %{"id" => id, "location" => location}) when is_binary(location) do
    with_record(conn, "task", id, fn user, task ->
      attrs = location |> MarskalWeb.TaskComponents.parse_location() |> Tasks.location_attrs()
      save(conn, user, task, &Tasks.update_task(&1, &2, attrs, &3))
    end)
  end

  ## Tags (ADR 0005)

  def tag_search(conn, %{"type" => type, "id" => id} = params) when type in ~w(task project) do
    with_record(conn, type, id, fn user, record ->
      json(conn, InspectorProps.tag_suggestions(user, record, params["query"] || ""))
    end)
  end

  def tag(conn, %{"type" => type, "id" => id, "tag_id" => tag_id})
      when type in ~w(task project) do
    with_record(conn, type, id, fn user, record -> link_tag(conn, user, record, :tag, tag_id) end)
  end

  def untag(conn, %{"type" => type, "id" => id, "tag_id" => tag_id})
      when type in ~w(task project) do
    with_record(conn, type, id, fn user, record ->
      link_tag(conn, user, record, :untag, tag_id)
    end)
  end

  # Enter in the tag field: the first suggestion for what is typed, or a
  # new tag of that name inside `parent_id` when nothing matches. With
  # `create`, always the new tag.
  def tag_pick(conn, %{"type" => type, "id" => id, "query" => query} = params)
      when type in ~w(task project) and is_binary(query) do
    with_record(conn, type, id, fn user, record ->
      first =
        if params["create"] in [true, "true"],
          do: nil,
          else: List.first(InspectorProps.tag_suggestions(user, record, query).results)

      case first do
        %{id: tag_id} -> link_tag(conn, user, record, :tag, tag_id)
        nil -> create_and_link(conn, user, record, query, params["parent_id"])
      end
    end)
  end

  defp link_tag(conn, user, record, action, tag_id) do
    command = Ecto.UUID.generate(version: 7)

    result =
      case {record, action} do
        {%Task{}, :tag} -> Tags.tag_task(user, record.id, tag_id, command)
        {%Task{}, :untag} -> Tags.untag_task(user, record.id, tag_id, command)
        {%Project{}, :tag} -> Tags.tag_project(user, record.id, tag_id, command)
        {%Project{}, :untag} -> Tags.untag_project(user, record.id, tag_id, command)
      end

    case result do
      {:ok, _link} -> answer(conn, user, record)
      {:error, _} -> Shell.refuse(conn, %{message: gettext("Could not change the tags.")})
    end
  end

  defp create_and_link(conn, user, record, query, parent_id) do
    attrs = %{
      "name" => query,
      "parent_id" => if(parent_id in [nil, ""], do: nil, else: parent_id)
    }

    case Tags.create_tag(user, attrs, Ecto.UUID.generate(version: 7)) do
      {:ok, tag} ->
        link_tag(conn, user, record, :tag, tag.id)

      {:error, %Ecto.Changeset{} = changeset} ->
        Shell.refuse(conn, %{message: error_message(changeset)})

      {:error, _} ->
        Shell.refuse(conn, %{message: gettext("Could not create the tag.")})
    end
  end

  ## Dates (ADR 0006, ADR 0032)

  # Typing in a date field reads the text and says what it means.
  def date_preview(conn, %{"type" => type, "id" => id, "key" => key} = params)
      when type in ~w(task project) and key in @date_keys do
    with_record(conn, type, id, fn user, record ->
      json(conn, InspectorProps.date_preview(user, record, key, params["text"] || ""))
    end)
  end

  # Enter, or leaving the field, saves what it reads as.
  def date_commit(conn, %{"type" => type, "id" => id, "key" => key} = params)
      when type in ~w(task project) and key in @date_keys do
    with_record(conn, type, id, fn user, record ->
      case DateFields.commit(key, params["text"] || "", record, user) do
        {:ok, attrs} -> save(conn, user, record, &update_record(record, &1, &2, attrs, &3))
        :error -> Shell.refuse(conn, %{key => gettext("Can't read that as a day.")})
      end
    end)
  end

  # A month of the calendar: the field's own, or `month`.
  def calendar(conn, %{"type" => type, "id" => id, "key" => key} = params)
      when type in ~w(task project) and key in @date_keys do
    with_record(conn, type, id, fn user, record ->
      json(conn, %{calendar: InspectorProps.calendar(user, record, key, params["month"])})
    end)
  end

  # A day picked in the calendar keeps the field's time of day.
  def date_pick(conn, %{"type" => type, "id" => id, "key" => key, "date" => iso})
      when type in ~w(task project) and key in @date_keys and is_binary(iso) do
    with_record(conn, type, id, fn user, record ->
      case Date.from_iso8601(iso) do
        {:ok, date} ->
          attrs = DateFields.pick(key, date, record, user)
          save(conn, user, record, &update_record(record, &1, &2, attrs, &3))

        {:error, _} ->
          Shell.refuse(conn, %{key => gettext("Can't read that as a day.")})
      end
    end)
  end

  ## Review (ADR 0026)

  # Picking an interval saves it, and the server moves the next review day
  # to match. A number saves once it reads as one.
  def review_interval(conn, %{"id" => id, "unit" => unit} = params) do
    with_record(conn, "project", id, fn user, project ->
      case ReviewIntervals.read(unit, params["count"]) do
        {:ok, interval} ->
          save(
            conn,
            user,
            project,
            &Projects.update_project(&1, &2, %{review_interval: interval}, &3)
          )

        :keep ->
          json(conn, %{status: :keep})

        :pending ->
          json(conn, %{status: :pending})

        {:error, message} ->
          Shell.refuse(conn, %{interval: message})
      end
    end)
  end

  def review_next_preview(conn, %{"id" => id} = params) do
    with_record(conn, "project", id, fn user, _project ->
      preview =
        case DateFields.read_day(params["text"] || "", user) do
          {:ok, date} -> Marskal.DateFormat.date(date, :long_year)
          :blank -> gettext("A reviewed project needs a next review day.")
          :error -> gettext("Can't read that as a day.")
        end

      json(conn, %{preview: preview})
    end)
  end

  def review_next(conn, %{"id" => id} = params) do
    with_record(conn, "project", id, fn user, project ->
      case DateFields.read_day(params["text"] || "", user) do
        {:ok, date} when date != project.next_review_on ->
          save(conn, user, project, &Projects.update_project(&1, &2, %{next_review_on: date}, &3))

        {:ok, _same} ->
          answer(conn, user, project)

        :blank ->
          Shell.refuse(conn, %{next: gettext("A reviewed project needs a next review day.")})

        :error ->
          Shell.refuse(conn, %{next: gettext("Can't read that as a day.")})
      end
    end)
  end

  def reviewed(conn, %{"id" => id}) do
    with_record(conn, "project", id, fn user, project ->
      case Projects.mark_reviewed(user, project.id, Ecto.UUID.generate(version: 7)) do
        {:ok, project} -> answer(conn, user, project)
        {:error, _} -> Shell.refuse(conn, %{message: gettext("Could not mark it reviewed.")})
      end
    end)
  end

  ## Helpers

  # The record the path names, if it is the user's; its changes are marked
  # as the requesting page's.
  defp with_record(conn, type, id, fun) do
    user = conn.assigns.current_scope.user
    selection = %{type: Map.get(@types, type), id: id}

    case InspectorProps.load(user, selection) do
      nil ->
        conn
        |> put_status(:not_found)
        |> json(%{errors: %{message: gettext("That item is not available.")}})

      record ->
        Shell.with_origin(conn, fn -> fun.(user, record) end)
    end
  end

  defp save(conn, user, record, update) do
    case update.(user, record.id, Ecto.UUID.generate(version: 7)) do
      {:ok, record} ->
        answer(conn, user, record)

      {:error, %Ecto.Changeset{} = changeset} ->
        Shell.refuse(conn, %{message: error_message(changeset)})

      {:error, :not_found} ->
        Shell.refuse(conn, %{message: gettext("That item is not available.")})

      {:error, _reason} ->
        Shell.refuse(conn, %{message: gettext("Could not save.")})
    end
  end

  # The fresh inspector, and the sidebar, which shows titles, folders,
  # states, and the inbox count.
  defp answer(conn, user, record),
    do: json(conn, %{inspector: InspectorProps.props(user, record), nav: nav(conn, user)})

  defp nav(conn, user), do: Shell.NavProps.build(user, Shell.visibility(conn))

  defp error_message(changeset) do
    {field, error} = hd(changeset.errors)
    "#{field_label(field)} #{MarskalWeb.CoreComponents.translate_error(error)}."
  end

  defp field_label(:url), do: "URL"
  defp field_label(field), do: Phoenix.Naming.humanize(field)
end
