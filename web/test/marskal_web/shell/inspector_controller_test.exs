defmodule MarskalWeb.Shell.InspectorControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Inertia.Testing
  import Marskal.AccountsFixtures

  alias Marskal.ProjectFolders
  alias Marskal.Projects
  alias Marskal.Tags
  alias Marskal.Tasks
  alias MarskalWeb.Shell.InspectorProps

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, project} = Projects.create_project(user, %{"title" => "Launch"}, command())

    {:ok, task} =
      Tasks.create_task(user, %{"title" => "Plan", "project_id" => project.id}, command())

    conn = conn |> log_in_user(user) |> put_req_header("accept", "application/json")
    %{conn: conn, user: user, project: project, task: task}
  end

  defp command, do: Ecto.UUID.generate(version: 7)

  defp base(type, id), do: "/next/shell/inspector/#{type}/#{id}"

  describe "props" do
    test "a task: its fields, location, parent, tags, flag, and dates", %{
      user: user,
      project: project,
      task: task
    } do
      {:ok, home} = Tags.create_tag(user, %{"name" => "Home"}, command())

      {:ok, garden} =
        Tags.create_tag(user, %{"name" => "Garden", "parent_id" => home.id}, command())

      {:ok, work} = Tags.create_tag(user, %{"name" => "Work"}, command())
      {:ok, _} = Tags.tag_task(user, task.id, garden.id, command())
      {:ok, _} = Tags.tag_project(user, project.id, work.id, command())
      {:ok, _} = Projects.update_project(user, project.id, %{flagged: true}, command())

      {:ok, child} =
        Tasks.create_task(
          user,
          %{"title" => "Dig", "parent_id" => task.id, "project_id" => project.id},
          command()
        )

      {:ok, _} =
        Tasks.update_task(
          user,
          task.id,
          %{"url" => "https://example.com/x", "due_at" => ~U[2030-01-10 15:00:00Z]},
          command()
        )

      props = InspectorProps.build(user, %{type: :task, id: task.id})

      assert %{
               type: :task,
               title: "Plan",
               url: "https://example.com/x",
               url_safe: true,
               flagged: false,
               flagged_by_project: true,
               location: %{value: value, text: "Launch"},
               parent: nil,
               tags: %{direct: [%{path: ["Home", "Garden"]}], inherited: [%{path: ["Work"]}]},
               dates: %{due: %{text: due_text, date: "2030-01-10"}, defer: %{text: ""}},
               meta: %{created: created}
             } = props

      assert value == project.id
      assert due_text =~ "2030"
      assert is_binary(created)
      assert Map.has_key?(props, :repeat)

      # The subtask goes by its parent's due date.
      child_props = InspectorProps.build(user, %{type: :task, id: child.id})
      assert child_props.parent == %{id: task.id, title: "Plan"}
      assert child_props.dates.due.inherited =~ "From above"
    end

    test "a project: its folder, tags, dates, and review", %{user: user, project: project} do
      {:ok, folder} = ProjectFolders.create_folder(user, %{"name" => "Studio"}, command())

      {:ok, _} =
        Projects.update_project(user, project.id, %{project_folder_id: folder.id}, command())

      props = InspectorProps.build(user, %{type: :project, id: project.id})

      assert %{
               type: :project,
               title: "Launch",
               folder_id: folder_id,
               folders: [%{name: "Studio"}],
               review: %{unit: _, last: "Not reviewed yet."}
             } = props

      assert folder_id == folder.id
      assert Map.has_key?(props, :repeat)
    end

    test "a folder's parents leave out itself and the folders inside it", %{user: user} do
      {:ok, top} = ProjectFolders.create_folder(user, %{"name" => "Top"}, command())

      {:ok, mid} =
        ProjectFolders.create_folder(user, %{"name" => "Mid", "parent_id" => top.id}, command())

      {:ok, _} =
        ProjectFolders.create_folder(user, %{"name" => "Low", "parent_id" => mid.id}, command())

      {:ok, _} = ProjectFolders.create_folder(user, %{"name" => "Other"}, command())

      props = InspectorProps.build(user, %{type: :folder, id: mid.id})
      assert %{type: :folder, name: "Mid", state: :active} = props
      assert props.parent_id == top.id
      assert Enum.map(props.parents, & &1.name) |> Enum.sort() == ["Other", "Top"]
    end

    test "a tag's parents leave out its own subtree", %{user: user} do
      {:ok, home} = Tags.create_tag(user, %{"name" => "Home"}, command())
      {:ok, _} = Tags.create_tag(user, %{"name" => "Garden", "parent_id" => home.id}, command())
      {:ok, _} = Tags.create_tag(user, %{"name" => "Work"}, command())

      props = InspectorProps.build(user, %{type: :tag, id: home.id})
      assert %{type: :tag, name: "Home", parents: [%{path: ["Work"]}]} = props
    end

    test "another user's record, a missing one, or a malformed id is nil", %{
      task: task,
      project: project
    } do
      other = user_fixture()
      assert InspectorProps.build(other, %{type: :task, id: task.id}) == nil
      assert InspectorProps.build(other, %{type: :project, id: project.id}) == nil

      assert InspectorProps.build(other, %{type: :task, id: Ecto.UUID.generate(version: 7)}) ==
               nil

      assert InspectorProps.build(other, %{type: :task, id: "not-a-uuid"}) == nil
      assert InspectorProps.build(other, nil) == nil
    end

    test "a page with ?task= in its query gets the inspector as a shared prop", %{
      conn: conn,
      project: project,
      task: task
    } do
      conn =
        conn
        |> put_req_header("accept", "text/html")
        |> get(~p"/next/projects/#{project.id}?task=#{task.id}")

      assert %{inspector: %{type: :task, title: "Plan"}} = inertia_props(conn)
    end
  end

  describe "fields" do
    test "saves a title, ignores a blank one, and answers with the inspector and nav", %{
      conn: conn,
      user: user,
      task: task
    } do
      conn = post(conn, base(:task, task.id), %{title: "Plan it"})
      assert %{"inspector" => %{"title" => "Plan it"}, "nav" => %{}} = json_response(conn, 200)

      conn = post(conn, base(:task, task.id), %{title: "  "})
      assert %{"inspector" => %{"title" => "Plan it"}} = json_response(conn, 200)
      assert Tasks.get_task(user, task.id).title == "Plan it"
    end

    test "says why it refuses a field", %{conn: conn, user: user, task: task} do
      conn = post(conn, base(:task, task.id), %{url: "javascript:alert(1)"})

      assert %{"errors" => %{"message" => "URL cannot use that scheme."}} =
               json_response(conn, 422)

      assert Tasks.get_task(user, task.id).url == nil
    end

    test "sets state, flag, and indefinite defer", %{conn: conn, user: user, task: task} do
      post(conn, base(:task, task.id), %{flagged: true}) |> json_response(200)

      post(conn, base(:task, task.id), %{deferred_indefinitely: true})
      |> json_response(200)

      post(conn, base(:task, task.id), %{state: "done"}) |> json_response(200)

      assert %{flagged: true, deferred_indefinitely: true, state: :done} =
               Tasks.get_task(user, task.id)
    end

    test "files a project, renames a folder and a tag", %{
      conn: conn,
      user: user,
      project: project
    } do
      {:ok, folder} = ProjectFolders.create_folder(user, %{"name" => "Studio"}, command())
      {:ok, tag} = Tags.create_tag(user, %{"name" => "Home"}, command())

      post(conn, base(:project, project.id), %{project_folder_id: folder.id})
      |> json_response(200)

      assert Projects.get_project(user, project.id).project_folder_id == folder.id

      post(conn, base(:project, project.id), %{project_folder_id: ""})
      |> json_response(200)

      assert Projects.get_project(user, project.id).project_folder_id == nil

      post(conn, base(:folder, folder.id), %{name: "Atelier"}) |> json_response(200)
      assert ProjectFolders.get_folder(user, folder.id).name == "Atelier"

      post(conn, base(:tag, tag.id), %{name: "House", state: "on_hold"})
      |> json_response(200)

      assert %{name: "House", state: :on_hold} = Tags.get_tag(user, tag.id)
    end

    test "deletes a task and a tag", %{conn: conn, user: user, task: task} do
      {:ok, tag} = Tags.create_tag(user, %{"name" => "Home"}, command())

      assert %{"inspector" => nil} = conn |> delete(base(:task, task.id)) |> json_response(200)
      assert Tasks.get_task(user, task.id) == nil

      assert %{"inspector" => nil} =
               conn |> delete(base(:tag, tag.id)) |> json_response(200)

      assert Tags.get_tag(user, tag.id) == nil
    end

    test "another user's records are not available", %{task: task, project: project} do
      other = user_fixture()
      conn = build_conn() |> log_in_user(other) |> put_req_header("accept", "application/json")

      assert %{"errors" => _} =
               conn |> post(base(:task, task.id), %{title: "Mine"}) |> json_response(404)

      assert %{"errors" => _} =
               conn |> delete(base(:project, project.id)) |> json_response(404)

      assert %{"errors" => _} =
               conn
               |> post(base(:task, task.id) <> "/tags/search", %{query: "x"})
               |> json_response(404)

      assert Marskal.Repo.get!(Tasks.Task, task.id).title == "Plan"
    end
  end

  describe "location" do
    test "lists the locations, narrows them, and moves the task", %{
      conn: conn,
      user: user,
      task: task
    } do
      {:ok, other} = Projects.create_project(user, %{"title" => "Garden"}, command())

      assert %{"results" => [%{"value" => "inbox"}, %{"value" => "none"} | projects]} =
               conn
               |> post(base(:task, task.id) <> "/locations", %{query: ""})
               |> json_response(200)

      assert Enum.count(projects) == 2

      assert %{"results" => [%{"value" => value, "path" => ["Garden"]}]} =
               conn
               |> post(base(:task, task.id) <> "/locations", %{query: "gard"})
               |> json_response(200)

      assert value == other.id

      assert %{"inspector" => %{"location" => %{"text" => "Garden"}}} =
               conn
               |> post(base(:task, task.id) <> "/location", %{location: other.id})
               |> json_response(200)

      conn
      |> post(base(:task, task.id) <> "/location", %{location: "inbox"})
      |> json_response(200)

      assert %{inbox: true, project_id: nil} = Tasks.get_task(user, task.id)
    end
  end

  describe "tags" do
    test "searches, adds the first match on Enter, creates one, and removes one", %{
      conn: conn,
      user: user,
      task: task
    } do
      {:ok, home} = Tags.create_tag(user, %{"name" => "Home"}, command())

      assert %{"results" => [%{"path" => ["Home"]}], "parents" => [_]} =
               conn
               |> post(base(:task, task.id) <> "/tags/search", %{query: "ho"})
               |> json_response(200)

      assert %{"inspector" => %{"tags" => %{"direct" => [%{"path" => ["Home"]}]}}} =
               conn
               |> post(base(:task, task.id) <> "/tags/pick", %{query: "ho", parent_id: ""})
               |> json_response(200)

      # A tag the task has is no longer suggested; nothing matches, so a new one.
      assert %{"results" => []} =
               conn
               |> post(base(:task, task.id) <> "/tags/search", %{query: "home"})
               |> json_response(200)

      assert %{"inspector" => %{"tags" => %{"direct" => direct}}} =
               conn
               |> post(base(:task, task.id) <> "/tags/pick", %{query: "Lawn", parent_id: home.id})
               |> json_response(200)

      assert ["Home", "Lawn"] in Enum.map(direct, & &1["path"])

      assert %{"inspector" => %{"tags" => %{"direct" => [%{"path" => ["Home", "Lawn"]}]}}} =
               conn
               |> delete(base(:task, task.id) <> "/tags/#{home.id}")
               |> json_response(200)
    end

    test "tags a project", %{conn: conn, user: user, project: project} do
      {:ok, work} = Tags.create_tag(user, %{"name" => "Work"}, command())

      assert %{"inspector" => %{"tags" => %{"direct" => [%{"path" => ["Work"]}]}}} =
               conn
               |> post(base(:project, project.id) <> "/tags/#{work.id}")
               |> json_response(200)
    end
  end

  describe "dates" do
    test "previews typed text, saves it, and refuses what it cannot read", %{
      conn: conn,
      user: user,
      task: task
    } do
      assert %{"kind" => "ok", "text" => _} =
               conn
               |> post(base(:task, task.id) <> "/dates/preview", %{key: "due", text: "tom"})
               |> json_response(200)

      assert %{"kind" => "error"} =
               conn
               |> post(base(:task, task.id) <> "/dates/preview", %{key: "due", text: "blorp"})
               |> json_response(200)

      assert %{"kind" => "same"} =
               conn
               |> post(base(:task, task.id) <> "/dates/preview", %{key: "due", text: ""})
               |> json_response(200)

      assert %{"inspector" => %{"dates" => %{"due" => %{"text" => text}}}} =
               conn
               |> post(base(:task, task.id) <> "/dates", %{key: "due", text: "tom"})
               |> json_response(200)

      assert text != ""
      assert Tasks.get_task(user, task.id).due_at

      assert %{"errors" => %{"due" => _}} =
               conn
               |> post(base(:task, task.id) <> "/dates", %{key: "due", text: "blorp"})
               |> json_response(422)

      conn
      |> post(base(:task, task.id) <> "/dates", %{key: "due", text: ""})
      |> json_response(200)

      assert Tasks.get_task(user, task.id).due_at == nil
    end

    test "shows a month and picks a day from it", %{conn: conn, user: user, project: project} do
      assert %{
               "calendar" => %{
                 "month" => "2030-03-01",
                 "weeks" => weeks,
                 "weekdays" => [_, _, _, _, _, _, _]
               }
             } =
               conn
               |> post(base(:project, project.id) <> "/dates/calendar", %{
                 key: "planned",
                 month: "2030-03-15"
               })
               |> json_response(200)

      assert Enum.count(weeks) == 6
      assert Enum.any?(List.flatten(weeks), &(&1["date"] == "2030-03-15" and not &1["outside"]))

      assert %{"inspector" => %{"dates" => %{"planned" => %{"date" => "2030-03-15"}}}} =
               conn
               |> post(base(:project, project.id) <> "/dates/pick", %{
                 key: "planned",
                 date: "2030-03-15"
               })
               |> json_response(200)

      assert Projects.get_project(user, project.id).planned_at
    end
  end

  describe "review" do
    test "sets the interval, the next day, and marks it reviewed", %{
      conn: conn,
      user: user,
      project: project
    } do
      path = base(:project, project.id) <> "/review"

      conn |> post(path <> "/interval", %{unit: "month", count: "3"}) |> json_response(200)
      assert Projects.get_project(user, project.id).review_interval == Duration.new!(month: 3)

      assert %{"status" => "pending"} =
               conn
               |> post(path <> "/interval", %{unit: "month", count: ""})
               |> json_response(200)

      assert %{"errors" => %{"interval" => _}} =
               conn
               |> post(path <> "/interval", %{unit: "month", count: "1.5"})
               |> json_response(422)

      assert %{"preview" => _} =
               conn
               |> post(path <> "/next/preview", %{text: "1/6/2031"})
               |> json_response(200)

      conn |> post(path <> "/next", %{text: "1/6/2031"}) |> json_response(200)
      assert Projects.get_project(user, project.id).next_review_on.year == 2031

      assert %{"inspector" => %{"review" => %{"last" => last}}} =
               conn |> post(path <> "/done") |> json_response(200)

      assert last =~ "Last reviewed"
    end
  end

  describe "new task" do
    test "a draft shows where it goes: project, parent, and the tags it gets", %{
      conn: conn,
      user: user,
      project: project,
      task: task
    } do
      {:ok, work} = Tags.create_tag(user, %{"name" => "Work"}, command())
      {:ok, home} = Tags.create_tag(user, %{"name" => "Home"}, command())
      {:ok, _} = Tags.tag_project(user, project.id, work.id, command())

      assert %{"draft" => draft} =
               conn
               |> post("/next/shell/inspector/draft", %{parent_id: task.id, tag_ids: [home.id]})
               |> json_response(200)

      assert draft["id"] == nil
      assert draft["location"] == %{"value" => project.id, "text" => "Launch"}
      assert draft["parent"] == %{"id" => task.id, "title" => "Plan"}
      assert draft["tags"]["direct"] == [%{"id" => home.id, "path" => ["Home"]}]
      assert draft["tags"]["inherited"] == [%{"id" => work.id, "path" => ["Work"]}]
      assert draft["dates"]["due"]["text"] == ""
    end

    test "a draft for the inbox, and another user's records left out", %{conn: conn} do
      other = user_fixture()
      {:ok, theirs} = Projects.create_project(other, %{"title" => "Theirs"}, command())
      {:ok, secret} = Tasks.create_task(other, %{"title" => "Secret"}, command())

      assert %{"draft" => draft} =
               conn
               |> post("/next/shell/inspector/draft", %{inbox: true})
               |> json_response(200)

      assert draft["location"]["value"] == "inbox"

      assert %{"draft" => draft} =
               conn
               |> post("/next/shell/inspector/draft", %{
                 project_id: theirs.id,
                 parent_id: secret.id
               })
               |> json_response(200)

      assert draft["location"]["value"] == "none"
      assert draft["parent"] == nil
    end
  end
end
