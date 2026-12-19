defmodule Marskal.Imports.Parser do
  @moduledoc """
  Reads a batch's payload as the format its source names. An upload's
  source is the format the user picked, so a file that is not that format
  fails, and says so (ADR 0013).
  """

  alias Marskal.Imports.OmnifocusAdapter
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
  defp format?(_omnifocus, batch), do: OmnifocusAdapter.match?(batch.payload, batch.filename)

  # Names the format the file is, when it is another one an upload takes.
  defp not_format(batch) do
    other =
      Enum.find(Marskal.Imports.upload_formats() -- [batch.source], &format?(&1, batch))

    case other do
      nil -> wrong_file(batch.source)
      other -> "#{wrong_file(batch.source)} #{looks_like(other)}"
    end
  end

  defp wrong_file("trello"), do: "This file is not a Trello board exported as JSON."

  defp wrong_file(_omnifocus),
    do: "This file is not an OmniFocus backup (.ofocus-backup, or a zip of one)."

  defp looks_like("trello"),
    do: "It looks like a Trello board: upload it under Upload a Trello board."

  defp looks_like(_omnifocus),
    do: "It looks like an OmniFocus backup: upload it under Upload an OmniFocus backup."

  defp noun("trello"), do: "Trello board"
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
