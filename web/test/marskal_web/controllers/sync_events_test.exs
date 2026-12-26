defmodule MarskalWeb.SyncEventsTest do
  use MarskalWeb.ConnCase, async: true

  import Marskal.AccountsFixtures
  import Marskal.OAuthFixtures

  alias Marskal.Repo
  alias Marskal.Tasks

  setup %{conn: conn} do
    user = user_fixture()
    tokens = signed_in_device(user)
    authed = put_req_header(conn, "authorization", "Bearer " <> tokens.access_token)
    %{user: user, authed: authed, device: tokens.device}
  end

  describe "GET /api/v1/sync/events" do
    test "starts with the current cursor", %{user: user, authed: authed} do
      {:ok, _} = Tasks.create_task(user, %{title: "Milk"}, Ecto.UUID.generate(version: 7))
      cursor = latest(user)

      {conn, body} = authed |> open(user) |> stop()

      assert get_resp_header(conn, "content-type") == ["text/event-stream; charset=utf-8"]
      assert get_resp_header(conn, "x-accel-buffering") == ["no"]
      assert body =~ "retry: 5000\n\n"
      assert events(body) == [cursor]
    end

    test "sends nothing on connect when Last-Event-ID has the cursor", %{
      user: user,
      authed: authed
    } do
      {:ok, _} = Tasks.create_task(user, %{title: "Milk"}, Ecto.UUID.generate(version: 7))

      {_conn, body} =
        authed
        |> put_req_header("last-event-id", Integer.to_string(latest(user)))
        |> open(user)
        |> stop()

      assert events(body) == []
    end

    test "a burst of writes is one event with the latest cursor", %{user: user, authed: authed} do
      stream = open(authed, user)

      # Inside a transaction the writes broadcast nothing, so the burst is
      # sent at once afterwards: three inserts can outlast the test's 20 ms
      # coalesce window on a busy runner.
      {:ok, tasks} =
        Repo.transaction(fn ->
          for title <- ["One", "Two", "Three"] do
            {:ok, task} =
              Tasks.create_task(user, %{title: title}, Ecto.UUID.generate(version: 7))

            task
          end
        end)

      for task <- tasks, do: Marskal.Changes.broadcast(user, "task", task.id)

      Process.sleep(100)
      {_conn, body} = stop(stream)

      assert events(body) == [0, latest(user)]
    end

    test "another user's writes send nothing", %{user: user, authed: authed} do
      stream = open(authed, user)
      other = user_fixture()
      {:ok, _} = Tasks.create_task(other, %{title: "Not yours"}, Ecto.UUID.generate(version: 7))

      Process.sleep(100)
      {_conn, body} = stop(stream)

      assert events(body) == [0]
    end

    test "ends when the device is signed out", %{user: user, authed: authed, device: device} do
      stream = open(authed, user)
      Repo.delete!(device)

      conn = Task.await(stream.task, 2_000)
      assert conn.state == :chunked
    end

    test "needs a token with sync:read", %{conn: conn, user: user} do
      assert conn |> get(~p"/api/v1/sync/events") |> json_response(401)

      write_only = signed_in_device(user, %{"scope" => "sync:write"})

      assert conn
             |> put_req_header("authorization", "Bearer " <> write_only.access_token)
             |> get(~p"/api/v1/sync/events")
             |> json_response(403) == %{"error" => "insufficient_scope"}
    end
  end

  # Opens the stream in a task, and returns once it has sent the current
  # cursor and listens for changes.
  defp open(conn, user) do
    task = Task.async(fn -> get(conn, ~p"/api/v1/sync/events") end)
    wait_until_listening(task.pid, user, System.monotonic_time(:millisecond) + 10_000)
    %{task: task}
  end

  defp stop(%{task: task}) do
    send(task.pid, :stop)
    conn = Task.await(task)
    {conn, conn.resp_body}
  end

  defp subscribed?(pid, user) do
    Marskal.PubSub
    |> Registry.lookup("changes:user:#{user.id}")
    |> Enum.any?(fn {subscriber, _} -> subscriber == pid end)
  end

  # The first request can spend over a second loading modules while the rest
  # of the suite loads its own, so the deadline is far above the usual few
  # milliseconds.
  defp wait_until_listening(pid, user, deadline) do
    cond do
      subscribed?(pid, user) and in_loop?(pid) ->
        :ok

      not Process.alive?(pid) ->
        flunk("the stream ended before it listened for changes")

      System.monotonic_time(:millisecond) > deadline ->
        flunk("the stream never listened for changes")

      true ->
        Process.sleep(5)
        wait_until_listening(pid, user, deadline)
    end
  end

  # The stream subscribes before it sends the current cursor. A write between
  # the two would be in that first event instead of one of its own.
  defp in_loop?(pid) do
    Process.info(pid, :current_function) ==
      {:current_function, {MarskalWeb.SyncEvents, :loop, 2}}
  end

  # The cursors the stream sent, in order.
  defp events(body) do
    ~r/^id: (\d+)\nevent: changed\ndata: \{"cursor":(\d+)\}\n\n/m
    |> Regex.scan(body)
    |> Enum.map(fn [_, id, data] ->
      assert id == data
      String.to_integer(id)
    end)
  end

  defp latest(user) do
    import Ecto.Query

    Repo.one(from c in Marskal.Changes.Change, where: c.user_id == ^user.id, select: max(c.id)) ||
      0
  end
end
