defmodule MarskalWeb.Shell.RepeatController do
  @moduledoc """
  The repeat panel's endpoints (ADR 0007, ADR 0043), for a task or project
  the user owns, named by `kind` and `id`.

  - `draft`: the rule dialog's draft and the dates it gives, after the
    form's values or a row added or removed (`MarskalWeb.Shell.RepeatDraft`).
    It changes nothing.
  - `history`: the History dialog.
  - `save`, `pause`, `resume`, `stop`: the writes. Each answers with the
    inspector's props, which hold the panel's (`RepeatProps`), or the
    reason it could not, as the panel says it.
  """

  use MarskalWeb, :controller

  alias Marskal.Accounts
  alias Marskal.Projects
  alias Marskal.Recurrence
  alias Marskal.Recurrence.Series
  alias Marskal.Tasks
  alias MarskalWeb.Shell
  alias MarskalWeb.Shell.RepeatDraft
  alias MarskalWeb.Shell.RepeatProps

  def draft(conn, params) do
    with_record(conn, params, fn user, _kind, record ->
      series = series(user, record)
      date = Marskal.Dates.today(Accounts.timezone(user))

      draft =
        case params["draft"] do
          nil -> RepeatDraft.open(series, record, user)
          json -> json |> RepeatDraft.from_json(date) |> apply_form(params, date)
        end

      draft =
        case {params["op"], index(params["index"])} do
          {"add_row", index} when is_integer(index) -> RepeatDraft.add_row(draft, index)
          {"remove_row", index} when is_integer(index) -> RepeatDraft.remove_row(draft, index)
          _ -> draft
        end

      json(conn, %{repeat_dialog: RepeatDraft.dialog(draft, series, record, user)})
    end)
  end

  def history(conn, params) do
    with_record(conn, params, fn user, kind, record ->
      case series(user, record) do
        nil -> not_found(conn, kind)
        series -> json(conn, %{repeat_history: RepeatProps.history(user, series, record.title)})
      end
    end)
  end

  def save(conn, params) do
    with_record(conn, params, fn user, kind, record ->
      zone = Accounts.timezone(user)
      date = Marskal.Dates.today(zone)
      series = series(user, record)
      draft = params["draft"] |> RepeatDraft.from_json(date) |> apply_form(params, date)
      attrs = RepeatDraft.to_attrs(draft, zone)
      starts_at = RepeatDraft.starts_at(draft, record, zone)

      result =
        Shell.with_origin(conn, fn ->
          write_series(user, kind, record, series, attrs, starts_at)
        end)

      answer(conn, user, kind, record, result)
    end)
  end

  # Changes the record's series, or makes the record a new series' first
  # occurrence, starting at `starts_at`.
  defp write_series(user, _kind, _record, %Series{} = series, attrs, _starts_at),
    do: Recurrence.update_series(user, series.id, attrs, command())

  defp write_series(user, :task, record, nil, attrs, starts_at),
    do: Recurrence.repeat_task(user, record.id, attrs, command(), starts_at: starts_at)

  defp write_series(user, :project, record, nil, attrs, starts_at),
    do: Recurrence.repeat_project(user, record.id, attrs, command(), starts_at: starts_at)

  def pause(conn, params) do
    with_series(conn, params, fn user, kind, record, series ->
      result =
        Shell.with_origin(conn, fn -> Recurrence.stop_series(user, series.id, command()) end)

      answer(conn, user, kind, record, result)
    end)
  end

  def resume(conn, params) do
    with_series(conn, params, fn user, kind, record, series ->
      result =
        Shell.with_origin(conn, fn ->
          Recurrence.update_series(user, series.id, %{stopped_at: nil}, command())
        end)

      answer(conn, user, kind, record, result)
    end)
  end

  def stop(conn, params) do
    with_series(conn, params, fn user, kind, record, series ->
      result =
        Shell.with_origin(conn, fn -> Recurrence.delete_series(user, series.id, command()) end)

      answer(conn, user, kind, record, result)
    end)
  end

  defp apply_form(draft, %{"params" => form}, date) when is_map(form),
    do: RepeatDraft.apply_params(draft, form, draft.next || date)

  defp apply_form(draft, _params, _date), do: draft

  defp answer(conn, user, kind, record, {:ok, _series}),
    do: json(conn, %{inspector: Shell.InspectorProps.build(user, %{type: kind, id: record.id})})

  defp answer(conn, _user, kind, _record, {:error, reason}),
    do: Shell.refuse(conn, %{repeat: message(reason, kind)})

  defp with_record(conn, %{"kind" => kind, "id" => id}, fun) when kind in ["task", "project"] do
    user = conn.assigns.current_scope.user
    kind = RepeatProps.kind_atom(kind)

    case get_record(user, kind, id) do
      nil -> not_found(conn, kind)
      record -> fun.(user, kind, record)
    end
  end

  defp with_record(conn, _params, _fun),
    do: conn |> put_status(:not_found) |> json(%{errors: %{repeat: gettext("Not found.")}})

  defp with_series(conn, params, fun) do
    with_record(conn, params, fn user, kind, record ->
      case series(user, record) do
        nil -> not_found(conn, kind)
        series -> fun.(user, kind, record, series)
      end
    end)
  end

  defp get_record(user, :task, id), do: Tasks.get_task(user, id)
  defp get_record(user, :project, id), do: Projects.get_project(user, id)

  defp series(user, record), do: record.series_id && Recurrence.get_series(user, record.series_id)

  defp not_found(conn, kind),
    do: conn |> put_status(:not_found) |> json(%{errors: %{repeat: message(:not_found, kind)}})

  defp index(index) when is_integer(index), do: index

  defp index(index) when is_binary(index) do
    case Integer.parse(index) do
      {index, ""} -> index
      _ -> nil
    end
  end

  defp index(_index), do: nil

  defp command, do: Ecto.UUID.generate(version: 7)

  defp message(%Ecto.Changeset{errors: [{field, error} | _]}, _kind),
    do: "#{field_label(field)} #{MarskalWeb.CoreComponents.translate_error(error)}."

  defp message(:already_repeating, :task), do: gettext("This task already repeats.")
  defp message(:already_repeating, :project), do: gettext("This project already repeats.")
  defp message(:not_found, :task), do: gettext("That task is not available.")
  defp message(:not_found, :project), do: gettext("That project is not available.")
  defp message(_reason, _kind), do: gettext("Could not save.")

  defp field_label(:anchor), do: "The date it moves"
  defp field_label(:interval), do: "Every"
  defp field_label(:weekdays), do: "Weekdays"
  defp field_label(:on_days), do: "The days"
  defp field_label(:end_count), do: "The number of times"
  defp field_label(:ends_at), do: "The last day"
  defp field_label(field), do: Phoenix.Naming.humanize(field)
end
