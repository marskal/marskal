defmodule MarskalWeb.AgendaEmailTest do
  use Marskal.DataCase, async: true
  use Oban.Testing, repo: Marskal.Repo

  import Swoosh.TestAssertions

  alias Marskal.Accounts
  alias Marskal.AccountsFixtures
  alias Marskal.AgendaEmail
  alias Marskal.Dates
  alias Marskal.Projects
  alias Marskal.Tasks
  alias MarskalWeb.AgendaEmail.DeliverJob
  alias MarskalWeb.AgendaEmail.ScheduleJob

  @zone "Europe/Copenhagen"

  setup do
    %{user: opted_in(AccountsFixtures.user_fixture(%{email: "kim@marskal.example"}))}
  end

  describe "recipients" do
    # 07:30 UTC is 08:30 in Copenhagen in winter.
    @now ~U[2026-11-30 07:30:00Z]

    test "users with the email on whose send time has passed, with their day", %{user: user} do
      later = opted_in(AccountsFixtures.user_fixture(), %{agenda_email_at: "09:00"})
      off = AccountsFixtures.user_fixture()
      unconfirmed = opted_in(AccountsFixtures.unconfirmed_user_fixture())

      # 02:30 the same day in New York: not yet.
      west = opted_in(AccountsFixtures.user_fixture(), %{timezone: "America/New_York"})

      ids = for {u, date} <- AgendaEmail.recipients(@now), do: {u.id, date}

      assert {user.id, ~D[2026-11-30]} in ids
      refute Enum.any?(ids, fn {id, _} -> id in [later.id, off.id, unconfirmed.id, west.id] end)
    end
  end

  describe "deliver" do
    test "lists what is due, overdue, and planned, each task once", %{user: user} do
      today = Dates.today(@zone)
      {:ok, project} = Projects.create_project(user, %{"title" => "Household"}, command_id())

      task(user, "Pay rent", due_at: at(Date.add(today, -2), :due_at), project_id: project.id)

      task(user, "Call the plumber",
        due_at: at(today, :due_at),
        planned_at: at(today, :planned_at)
      )

      task(user, "Water the plants", planned_at: at(today, :planned_at))
      task(user, "Next week's thing", due_at: at(Date.add(today, 7), :due_at))
      done = task(user, "Already done", due_at: at(today, :due_at))
      {:ok, _} = Tasks.update_task(user, done.id, %{state: :done}, command_id())

      assert {:ok, email} = MarskalWeb.AgendaEmail.deliver(user, today)
      assert_email_sent(to: "kim@marskal.example")

      assert email.subject =~ "Your agenda for"
      assert email.headers["X-Marskal-Email"] == "agenda"
      [due, planned] = String.split(email.text_body, "Planned\n")

      assert due =~ "Due and overdue"
      assert due =~ "- Pay rent\n  Overdue, due"
      assert due =~ "· Household"
      assert due =~ "- Call the plumber\n  Due 17:00"
      assert planned =~ "- Water the plants\n  Planned 09:00"
      refute planned =~ "Call the plumber"
      refute email.text_body =~ "Next week's thing"
      refute email.text_body =~ "Already done"
    end

    test "sends nothing on an empty day", %{user: user} do
      assert MarskalWeb.AgendaEmail.deliver(user, Dates.today(@zone)) == :empty
      assert_no_email_sent()
    end

    test "sends nothing once the email is off", %{user: user} do
      task(user, "Pay rent", due_at: at(Dates.today(@zone), :due_at))
      {:ok, _} = Accounts.update_preferences(user, %{agenda_email: false}, command_id())

      assert MarskalWeb.AgendaEmail.deliver(user, Dates.today(@zone)) == :off
      assert_no_email_sent()
    end
  end

  describe "jobs" do
    test "each user gets one job a day, however often the schedule runs", %{user: user} do
      {:ok, _} = Accounts.update_preferences(user, %{agenda_email_at: "00:00"}, command_id())

      assert :ok = perform_job(ScheduleJob, %{})
      assert :ok = perform_job(ScheduleJob, %{})

      on = Date.to_iso8601(Dates.today(@zone))

      assert [%{args: %{"user_id" => id, "on" => ^on}}] =
               all_enqueued(worker: DeliverJob) |> Enum.filter(&(&1.args["user_id"] == user.id))

      assert id == user.id
    end

    test "the job sends the day it was queued for", %{user: user} do
      today = Dates.today(@zone)
      task(user, "Pay rent", due_at: at(today, :due_at))

      assert :ok = perform_job(DeliverJob, %{user_id: user.id, on: Date.to_iso8601(today)})
      assert_email_sent(subject: "Your agenda for #{Marskal.DateFormat.date(today, :long)}")
    end
  end

  test "the send time is on a quarter hour", %{user: user} do
    {:ok, preferences} =
      Accounts.update_preferences(user, %{agenda_email_at: "06:52:30"}, command_id())

    assert preferences.agenda_email_at == ~T[06:45:00]
  end

  defp opted_in(user, attrs \\ %{}) do
    attrs = Map.merge(%{agenda_email: true, agenda_email_at: "08:00"}, attrs)
    {:ok, _} = Accounts.update_preferences(user, attrs, command_id())
    Accounts.get_user!(user.id)
  end

  defp task(user, title, attrs) do
    attrs = Map.new(attrs) |> Map.merge(%{title: title, inbox: false})
    {:ok, task} = Tasks.create_task(user, attrs, command_id())
    task
  end

  defp at(date, field), do: Dates.from_local(date, nil, field, @zone)

  defp command_id, do: Ecto.UUID.generate(version: 7)
end
