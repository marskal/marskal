defmodule MarskalWeb.AgendaEmail do
  @moduledoc """
  The daily agenda email (ADR 0042). `Marskal.AgendaEmail` picks who gets
  it and what it lists; this writes it, since its text is translated
  (ADR 0028), and `ScheduleJob` and `DeliverJob` send it.

  Each task is a line with its title, and under it when it is due or
  planned and where it lives. Dates are on the user's clock, in their
  locale (ADR 0027). `X-Marskal-Email: agenda` marks it for mail filters.
  """

  use Gettext, backend: MarskalWeb.Gettext
  use MarskalWeb, :verified_routes

  import Swoosh.Email

  alias Marskal.DateFormat
  alias Marskal.Dates

  @doc """
  Sends `user` the agenda for `date`, unless it is empty or the user has
  turned the email off. Returns `{:ok, email}`, `:empty`, or `:off`.
  """
  def deliver(user, date) do
    preferences = Marskal.Accounts.preferences(user)
    agenda = Marskal.AgendaEmail.agenda(user, date)

    cond do
      not preferences.agenda_email -> :off
      Marskal.AgendaEmail.empty?(agenda) -> :empty
      true -> user |> email(preferences, date, agenda) |> send_email()
    end
  end

  defp send_email(email) do
    with {:ok, _metadata} <- Marskal.Mailer.deliver(email), do: {:ok, email}
  end

  @doc false
  def email(user, preferences, date, agenda) do
    opts = [zone: preferences.timezone, locale: preferences.locale, today: date]

    new()
    |> to(user.email)
    |> header("X-Marskal-Email", "agenda")
    |> from(Application.fetch_env!(:marskal, :mail_from))
    |> subject(
      gettext("Your agenda for %{day}",
        day: DateFormat.date(date, :long, locale: preferences.locale)
      )
    )
    |> text_body(body(user, agenda, opts))
  end

  defp body(user, agenda, opts) do
    sections =
      [
        section(gettext("Due and overdue"), agenda.due, :due_at, opts),
        section(gettext("Planned"), agenda.planned, :planned_at, opts)
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.join("\n")

    gettext(
      """
      Hi %{name},

      This is your agenda for today.

      %{sections}
      See it in Marskal: %{agenda_url}

      You get this email because you turned on the daily agenda. To stop it, or to change when it comes, go to your settings: %{settings_url}
      """,
      name: user.name || user.email,
      sections: sections,
      agenda_url: url(~p"/agenda"),
      settings_url: url(~p"/users/settings")
    )
  end

  defp section(_heading, [], _field, _opts), do: nil

  defp section(heading, entries, field, opts) do
    lines = Enum.map_join(entries, "\n", &entry(&1, field, opts))
    "#{heading}\n\n#{lines}\n"
  end

  defp entry(%{task: task} = entry, field, opts) do
    details =
      Enum.reject([when_text(Map.fetch!(entry, field), field, opts), place(task)], &is_nil/1)

    "- #{task.title}\n  #{Enum.join(details, " · ")}"
  end

  # Today's are at a time; earlier days' are on a day, so overdue shows.
  defp when_text(nil, _field, _opts), do: nil

  defp when_text(at, field, opts) do
    {day, time} = Dates.to_local(at, opts[:zone])

    if Date.before?(day, opts[:today]) do
      day = DateFormat.date(day, :day_month, locale: opts[:locale])

      if field == :due_at,
        do: gettext("Overdue, due %{day}", day: day),
        else: gettext("Planned %{day}", day: day)
    else
      time = DateFormat.time(time, locale: opts[:locale])

      if field == :due_at,
        do: gettext("Due %{time}", time: time),
        else: gettext("Planned %{time}", time: time)
    end
  end

  defp place(%{inbox: true}), do: gettext("Inbox")
  defp place(%{project: %{title: title}}), do: title
  defp place(_task), do: nil
end
