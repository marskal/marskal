defmodule Marskal.Imports.Parser do
  @moduledoc """
  Reads a batch's payload as the format its source names. An upload's
  source is the format the user picked, so a file that is not that format
  fails, and says so (ADR 0013).
  """

  alias Marskal.Imports.OmnifocusAdapter
  alias Marskal.Imports.TaskpaperAdapter
  alias Marskal.Imports.TodoistAdapter
  alias Marskal.Imports.TrelloAdapter
  alias Marskal.Repo

  def call(batch) do
    batch = Marskal.Imports.load_payload(batch)

    cond do
      batch.source == "todoist" ->
        preview(batch, TodoistAdapter.parse(batch.payload))

      not format?(batch.source, batch) ->
        fail!(batch, not_format(batch))

      batch.source == "trello" ->
        preview(batch, TrelloAdapter.parse(batch.payload))

      batch.source == "taskpaper" ->
        kind_of = Marskal.Imports.kind_of(batch)
        preview(batch, TaskpaperAdapter.parse(batch.payload, kind_of: kind_of))

      true ->
        preview(batch, OmnifocusAdapter.parse(batch.payload, filename: batch.filename))
    end
  rescue
    error in ArgumentError ->
      fail!(batch, error.message)

    # reach:disable-next-line bare_rescue -- an unreadable file of any kind fails the batch
    error ->
      fail!(batch, "Could not read this #{noun(batch.source)} (#{error.__struct__}).")
  end

  defp format?("trello", batch), do: TrelloAdapter.match?(batch.payload)
  defp format?("taskpaper", batch), do: TaskpaperAdapter.match?(batch.payload)
  defp format?(_omnifocus, batch), do: OmnifocusAdapter.match?(batch.payload, batch.filename)

  # Names the format the file is, when it is another one an upload takes.
  # Almost any text reads as TaskPaper, so it is the last guess.
  defp not_format(batch) do
    other =
      Marskal.Imports.upload_formats()
      |> Enum.sort_by(&(&1 == "taskpaper"))
      |> Kernel.--([batch.source])
      |> Enum.find(&format?(&1, batch))

    case other do
      nil -> wrong_file(batch)
      other -> "#{wrong_file(batch)} #{looks_like(other)}"
    end
  end

  defp wrong_file(%{source: "trello"}), do: "This file is not a Trello board exported as JSON."

  defp wrong_file(%{source: "taskpaper", payload: payload}) when is_binary(payload) do
    if String.valid?(payload),
      do:
        "This file is not a TaskPaper outline. A task starts with a dash, and a project ends with a colon.",
      else: "This file is not UTF-8 text."
  end

  defp wrong_file(%{source: "taskpaper"}),
    do:
      "This file is not a TaskPaper outline. A task starts with a dash, and a project ends with a colon."

  defp wrong_file(_omnifocus_batch),
    do: "This file is not an OmniFocus backup (.ofocus-backup, or a zip of one)."

  defp looks_like("trello"),
    do: "It looks like a Trello board: upload it under Upload a Trello board."

  defp looks_like("taskpaper"),
    do: "It looks like a TaskPaper outline: upload it under Upload a TaskPaper file."

  defp looks_like(_omnifocus),
    do: "It looks like an OmniFocus backup: upload it under Upload an OmniFocus backup."

  defp noun("trello"), do: "Trello board"
  defp noun("taskpaper"), do: "outline"
  defp noun(_source), do: "backup"

  defp preview(batch, graph) do
    batch
    |> Ecto.Changeset.change(%{
      source: graph.source,
      status: :previewed,
      stats: Marskal.Imports.Graph.stats(graph),
      error_message: nil
    })
    |> Repo.update!()
  end

  defp fail!(batch, message) do
    batch
    |> Ecto.Changeset.change(%{status: :failed, error_message: message})
    # The payload may not be loaded, so force the clear.
    |> Ecto.Changeset.force_change(:payload, nil)
    |> Repo.update!()
  end
end
