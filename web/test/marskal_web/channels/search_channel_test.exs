defmodule MarskalWeb.SearchChannelTest do
  use Marskal.DataCase, async: true

  import Phoenix.ChannelTest
  import Marskal.AccountsFixtures

  alias Marskal.ProjectFolders
  alias Marskal.Projects
  alias Marskal.Tags
  alias Marskal.Tasks

  @endpoint MarskalWeb.Endpoint

  # Opening loads the targets, which can take a while under a full parallel
  # run; the default wait is 100 ms.
  @reply_timeout 2000

  setup do
    user = user_fixture()
    {:ok, work} = ProjectFolders.create_folder(user, %{"name" => "Work"}, command())

    {:ok, website} =
      Projects.create_project(
        user,
        %{"title" => "Website", "project_folder_id" => work.id},
        command()
      )

    {:ok, home} = Tags.create_tag(user, %{"name" => "Home"}, command())
    {:ok, _} = Tags.create_tag(user, %{"name" => "Garden", "parent_id" => home.id}, command())

    {:ok, _, socket} =
      MarskalWeb.ChangesSocket
      |> socket("changes_socket:#{user.id}", %{user: user})
      |> subscribe_and_join(MarskalWeb.SearchChannel, "search:#{user.id}")

    %{socket: socket, user: user, work: work, website: website}
  end

  test "joins only the user's own topic", %{user: user} do
    other = user_fixture()

    assert {:error, %{reason: "unauthorized"}} =
             MarskalWeb.ChangesSocket
             |> socket("changes_socket:#{user.id}", %{user: user})
             |> subscribe_and_join(MarskalWeb.SearchChannel, "search:#{other.id}")
  end

  describe "Go to" do
    test "opening answers the views", %{socket: socket} do
      ref = push(socket, "go_to:open", %{"visibility" => ""})
      assert_reply ref, :ok, %{results: results}, @reply_timeout

      assert [%{type: "view", id: "inbox", path: ["Inbox"], hidden: false} | _] = results

      assert Enum.map(results, & &1.id) ==
               ~w(inbox open agenda flagged review untagged import settings)
    end

    test "a query matches the targets loaded on open, ranked by the server",
         %{socket: socket, user: user, work: work, website: website} do
      ref = push(socket, "go_to:open", %{"visibility" => ""})
      assert_reply ref, :ok, _, @reply_timeout

      ref = push(socket, "go_to:query", %{"query" => "wo/web"})
      assert_reply ref, :ok, %{results: [result]}, @reply_timeout

      assert result == %{
               type: "project",
               id: website.id,
               path: ["Work", "Website"],
               state: "to_do",
               hidden: false
             }

      ref = push(socket, "go_to:query", %{"query" => "work"})
      assert_reply ref, :ok, %{results: [%{type: "folder", id: id} | _]}, @reply_timeout
      assert id == work.id

      ref = push(socket, "go_to:query", %{"query" => "home/gar"})

      assert_reply ref,
                   :ok,
                   %{results: [%{type: "tag", path: ["Home", "Garden"]}]},
                   @reply_timeout

      # Keys match what was loaded; a new project shows on the next open.
      {:ok, _} = Projects.create_project(user, %{"title" => "Webshop"}, command())
      ref = push(socket, "go_to:query", %{"query" => "webshop"})
      assert_reply ref, :ok, %{results: []}, @reply_timeout

      ref = push(socket, "go_to:open", %{"visibility" => ""})
      assert_reply ref, :ok, _, @reply_timeout
      ref = push(socket, "go_to:query", %{"query" => "webshop"})
      assert_reply ref, :ok, %{results: [%{path: ["Webshop"]}]}, @reply_timeout
    end
  end

  test "a query before its open asks for an open", %{socket: socket} do
    ref = push(socket, "go_to:query", %{"query" => "web"})
    assert_reply ref, :error, %{reason: "closed"}, @reply_timeout

    ref = push(socket, "location:query", %{"query" => "web"})
    assert_reply ref, :error, %{reason: "closed"}, @reply_timeout
  end

  describe "Location" do
    test "lists a task's locations, and narrows them", %{socket: socket, user: user} do
      {:ok, task} = Tasks.create_task(user, %{"title" => "Plan"}, command())
      {:ok, garden} = Projects.create_project(user, %{"title" => "Garden"}, command())

      ref = push(socket, "location:open", %{"task_id" => task.id})

      assert_reply ref,
                   :ok,
                   %{results: [%{value: "inbox"}, %{value: "none"} | projects]},
                   @reply_timeout

      assert Enum.count(projects) == 2

      ref = push(socket, "location:query", %{"query" => "gard"})
      assert_reply ref, :ok, %{results: [%{value: value, path: ["Garden"]}]}, @reply_timeout
      assert value == garden.id
    end

    test "refuses another user's task", %{socket: socket} do
      other = user_fixture()
      {:ok, task} = Tasks.create_task(other, %{"title" => "Theirs"}, command())

      ref = push(socket, "location:open", %{"task_id" => task.id})
      assert_reply ref, :error, %{reason: "not_found"}, @reply_timeout
    end
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
