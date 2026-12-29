defmodule Marskal.Imports do
  @moduledoc """
  Upload an OmniFocus backup, a Trello board, or a TaskPaper outline,
  preview it, and apply it.

  Parsing and applying run on the Oban `imports` queue. The upload request
  only stores the file and enqueues the job.
  """

  import Ecto.Query
  alias Marskal.Accounts.User
  alias Marskal.ImportBatch
  alias Marskal.ImportItem
  alias Marskal.Imports.ApplyJob
  alias Marskal.Imports.BundlePackager
  alias Marskal.Imports.Limits
  alias Marskal.Imports.OmnifocusAdapter
  alias Marskal.Imports.ParseJob
  alias Marskal.Imports.TaskpaperAdapter
  alias Marskal.Imports.Todoist
  alias Marskal.Imports.TrelloAdapter
  alias Marskal.ProjectFolders.ProjectFolder
  alias Marskal.Projects.Project
  alias Marskal.Repo
  alias Marskal.Tasks.Task

  # What an outline's line can be: its kind, and the link on its import item.
  @records [
    {:task, Task, :task_id},
    {:project, Project, :project_id},
    {:folder, ProjectFolder, :project_folder_id}
  ]

  def list_batches(%User{} = user) do
    ImportBatch
    |> where([b], b.user_id == ^user.id)
    |> order_by([b], desc: b.inserted_at, desc: b.id)
    |> Repo.all()
  end

  def get_batch(%User{} = user, id) when is_binary(id) do
    Repo.get_owned(ImportBatch, user, id)
  end

  @doc "The payload is not loaded by default. The jobs read it here."
  def load_payload(%ImportBatch{payload: nil, id: id} = batch) do
    payload = Repo.one(from b in ImportBatch, where: b.id == ^id, select: b.payload)
    %{batch | payload: payload}
  end

  def load_payload(%ImportBatch{} = batch), do: batch

  @doc """
  A function from a source id to the kind of the live task, project, or
  folder it stands for: the one an earlier import from this source made or
  linked, or the user's own record with that id. Nil when there is none.
  """
  def kind_of(%ImportBatch{user_id: user_id, source: source}) do
    imported =
      for {kind, schema, link} <- @records,
          source_id <- Repo.all(live_items(user_id, source, kind, schema, link)),
          into: %{},
          do: {source_id, kind}

    fn source_id -> imported[source_id] || own_kind(user_id, source_id) end
  end

  defp live_items(user_id, source, kind, schema, link) do
    from i in ImportItem,
      join: r in ^schema,
      on: r.id == field(i, ^link) and is_nil(r.discarded_at),
      where: i.user_id == ^user_id and i.source == ^source and i.kind == ^kind,
      select: i.source_id
  end

  defp own_kind(user_id, source_id) do
    case Ecto.UUID.cast(source_id) do
      {:ok, id} -> Enum.find_value(@records, &own_kind(user_id, id, &1))
      :error -> nil
    end
  end

  defp own_kind(user_id, id, {kind, schema, _link}) do
    live =
      from r in schema, where: r.id == ^id and r.user_id == ^user_id and is_nil(r.discarded_at)

    if Repo.exists?(live), do: kind
  end

  def rate_limited?(%User{} = user) do
    hour_ago = DateTime.add(DateTime.utc_now(:second), -3600, :second)
    limit = %Limits{}.imports_per_hour

    count =
      ImportBatch
      |> where([b], b.user_id == ^user.id and b.inserted_at > ^hour_ago)
      |> Repo.aggregate(:count)

    count >= limit
  end

  def ingest_upload(%User{} = user, params) when is_map(params) do
    if rate_limited?(user) do
      {:error, rate_limit_message()}
    else
      with {:ok, format} <- upload_format(params),
           {:ok, filename, bytes} <- read_payload(format, params) do
        insert_and_enqueue(user, %{
          user_id: user.id,
          source: format,
          channel: :file,
          status: :pending,
          filename: filename,
          payload: bytes
        })
      end
    end
  end

  @doc """
  Exchange a Todoist authorization code, store the sync snapshot, and enqueue
  parsing. The access token is not written to the batch.
  """
  def ingest_todoist(%User{} = user, code, redirect_uri) do
    if rate_limited?(user) do
      {:error, rate_limit_message()}
    else
      with {:ok, token} <- Todoist.exchange_code(code, redirect_uri),
           {:ok, payload, account} <- Todoist.fetch_snapshot(token) do
        insert_and_enqueue(user, %{
          user_id: user.id,
          source: "todoist",
          channel: :oauth,
          status: :pending,
          filename: "Todoist",
          external_account: account,
          payload: payload
        })
      end
    end
  end

  @doc """
  The file formats an upload can be: the source of its batch. The user
  picks one, and the parser holds the file to it (ADR 0013).
  """
  def upload_formats, do: [OmnifocusAdapter.key(), TrelloAdapter.key(), TaskpaperAdapter.key()]

  defp upload_format(%{"format" => format}) when is_binary(format) do
    if format in upload_formats(), do: {:ok, format}, else: {:error, choose_format_message()}
  end

  defp upload_format(_params), do: {:error, choose_format_message()}

  defp choose_format_message,
    do:
      "Choose what to import first: an OmniFocus backup, a Trello board, or a TaskPaper outline."

  defp rate_limit_message, do: "Too many imports in the last hour. Try again later."

  def enqueue_apply(%ImportBatch{status: :previewed} = batch) do
    result =
      Ecto.Multi.new()
      |> Ecto.Multi.update(
        :batch,
        Ecto.Changeset.change(batch, %{status: :applying, error_message: nil})
      )
      |> Oban.insert(:job, fn %{batch: batch} -> ApplyJob.new(%{batch_id: batch.id}) end)
      |> Repo.transaction()

    case result do
      {:ok, %{batch: batch}} -> {:ok, batch}
      {:error, :batch, _changeset, _} -> {:error, :not_ready}
    end
  end

  def enqueue_apply(%ImportBatch{}), do: {:error, :not_ready}

  defp insert_and_enqueue(_user, attrs) do
    changeset = ImportBatch.changeset(%ImportBatch{}, attrs)

    result =
      Ecto.Multi.new()
      |> Ecto.Multi.insert(:batch, changeset)
      |> Oban.insert(:job, fn %{batch: batch} -> ParseJob.new(%{batch_id: batch.id}) end)
      |> Repo.transaction()

    case result do
      {:ok, %{batch: batch}} -> {:ok, batch}
      {:error, :batch, changeset, _} -> {:error, error_text(changeset)}
    end
  end

  defp read_payload(format, %{"payload" => %Plug.Upload{} = upload}) do
    {:ok, safe_filename(upload.filename, format), File.read!(upload.path)}
  rescue
    error in File.Error -> {:error, Exception.message(error)}
  end

  defp read_payload("omnifocus", %{"bundle_files" => files} = params)
       when files not in [nil, "", []] do
    files = List.wrap(files)

    entries =
      Enum.with_index(files, fn
        %Plug.Upload{} = file, index ->
          path =
            params |> Map.get("bundle_paths") |> List.wrap() |> Enum.at(index) || file.filename

          {path, File.read!(file.path)}

        _other, _index ->
          nil
      end)

    if Enum.any?(entries, &is_nil/1) do
      {:error, "Choose an OmniFocus backup to upload."}
    else
      {:ok, "OmniFocus.ofocus-backup.zip", BundlePackager.call(entries)}
    end
  rescue
    error in [ArgumentError, File.Error] -> {:error, Exception.message(error)}
  end

  defp read_payload("trello", _params), do: {:error, "Choose a Trello board file to upload."}
  defp read_payload("taskpaper", _params), do: {:error, "Choose a TaskPaper file to upload."}
  defp read_payload(_format, _params), do: {:error, "Choose an OmniFocus backup to upload."}

  defp safe_filename(name, format) do
    base = name |> to_string() |> Path.basename() |> String.trim()

    base =
      cond do
        base != "" -> base
        format == "trello" -> "board.json"
        format == "taskpaper" -> "outline.taskpaper"
        true -> "OmniFocus.ofocus-backup"
      end

    String.slice(base, 0, 255)
  end

  defp error_text(changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(fn {msg, opts} ->
      Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
    |> Enum.flat_map(fn {_field, messages} -> messages end)
    |> List.first() ||
      "Could not save this import."
  end
end
