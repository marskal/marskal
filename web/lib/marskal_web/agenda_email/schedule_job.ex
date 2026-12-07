defmodule MarskalWeb.AgendaEmail.ScheduleJob do
  @moduledoc """
  Runs each quarter hour from Oban's cron and queues a `DeliverJob` for
  each user whose send time has passed today (ADR 0042). A job is unique
  per user and day, so each day sends once however often this runs.
  """

  use Oban.Worker, queue: :default, max_attempts: 1

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    DateTime.utc_now()
    |> Marskal.AgendaEmail.recipients()
    |> Enum.each(fn {user, date} ->
      %{user_id: user.id, on: Date.to_iso8601(date)}
      |> MarskalWeb.AgendaEmail.DeliverJob.new()
      |> Oban.insert!()
    end)
  end
end
