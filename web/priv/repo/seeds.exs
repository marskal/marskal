# Sample data for local development. Idempotent. Never required in production.
#
#   mix run priv/repo/seeds.exs
#
# Sign in as:
#   mts@marskal.test / H3mm3l1gh3d  — superuser, folders, projects, tasks,
#                                     tags, sections, a board;
#                                     en-DK dates, agenda home, Vim-style keys
#   kvp@marskal.test / H3mm3l1gh3d  — second user, one open task
#   edb@marskal.test / H3mm3l1gh3d  — Danish fixture: folders, projects,
#                                     tasks, tags, sections and boards,
#                                     reviews, and repeats.
#                                     Locale da, agenda home, Vim-style keys.
#                                     Loaded when the account has no projects yet.
#
# Existing tasks are left in place. Folders and projects are added when
# the account has none yet, and tags and sections when it has none of
# them, so an older database gains them. Preferences are set on every run. An account
# still at its old @marskal.example address moves to the new one, data and
# all. A name is set when the account has none.

password = "H3mm3l1gh3d"

defmodule Marskal.DevSeed do
  import Ecto.Query

  def user!(email, name, superuser, password) do
    user =
      case Marskal.Repo.get_by(Marskal.Accounts.User, email: email) || moved(email) do
        %Marskal.Accounts.User{} = user ->
          user

        nil ->
          %Marskal.Accounts.User{}
          |> Ecto.Changeset.change(%{
            email: email,
            hashed_password: Argon2.hash_pwd_salt(password),
            confirmed_at: DateTime.utc_now(:second),
            superuser: superuser
          })
          |> Marskal.Repo.insert!()
      end

    if user.name,
      do: user,
      else: user |> Ecto.Changeset.change(name: name) |> Marskal.Repo.update!()
  end

  # The seed accounts were @marskal.example until 2026-11.
  defp moved(email) do
    old = String.replace_suffix(email, "@marskal.test", "@marskal.example")

    case Marskal.Repo.get_by(Marskal.Accounts.User, email: old) do
      nil -> nil
      user -> user |> Ecto.Changeset.change(email: email) |> Marskal.Repo.update!()
    end
  end

  @doc """
  Draws `project` as `layout` and gives it sections in order, each
  `{name, titles}`: the project's root tasks with those titles are filed
  there, in their order. `cmd` names each command.
  """
  def sections!(
        user,
        project,
        layout,
        specs,
        cmd \\ fn _key -> Ecto.UUID.generate(version: 7) end
      ) do
    {:ok, _} =
      Marskal.Projects.update_project(
        user,
        project.id,
        %{layout: layout},
        cmd.("layout:#{project.id}")
      )

    for {name, titles} <- specs do
      {:ok, section} =
        Marskal.Sections.create_section(
          user,
          %{"name" => name, "project_id" => project.id},
          cmd.("section:#{project.id}:#{name}")
        )

      tasks =
        Marskal.Repo.all(
          from t in Marskal.Tasks.Task,
            where:
              t.user_id == ^user.id and t.project_id == ^project.id and is_nil(t.parent_id) and
                is_nil(t.discarded_at) and t.title in ^titles,
            order_by: [asc: t.rank, asc: t.id]
        )

      for task <- tasks do
        {:ok, _} =
          Marskal.Tasks.patch_task(
            user,
            task.id,
            %{"section_id" => section.id},
            cmd.("file:#{task.id}")
          )
      end
    end

    :ok
  end

  def none?(schema, user),
    do: not Marskal.Repo.exists?(from r in schema, where: r.user_id == ^user.id)

  # mts's tags: a waiting tag with a child, an on-hold Someday, and a
  # project tag its tasks inherit (ADR 0005).
  def tags!(user) do
    if none?(Marskal.Tags.Tag, user) do
      tag = fn name, parent ->
        attrs = if parent, do: %{name: name, parent_id: parent.id}, else: %{name: name}
        {:ok, tag} = Marskal.Tags.create_tag(user, attrs, Ecto.UUID.generate(version: 7))
        tag
      end

      waiting = tag.("Waiting", nil)
      waiting_client = tag.("Client", waiting)
      someday = tag.("Someday", nil)
      errands = tag.("Errands", nil)
      phone = tag.("Phone", nil)

      {:ok, _} =
        Marskal.Tags.set_tag_state(user, someday.id, :on_hold, Ecto.UUID.generate(version: 7))

      for {title, tag} <- [
            {"Set up analytics", waiting_client},
            {"Pick travel dates", someday},
            {"Get three cabinet quotes", phone},
            {"Buy milk", errands},
            {"Call the dentist", phone}
          ],
          task <-
            Marskal.Repo.all(
              from t in Marskal.Tasks.Task, where: t.user_id == ^user.id and t.title == ^title
            ) do
        {:ok, _} = Marskal.Tags.tag_task(user, task.id, tag.id, Ecto.UUID.generate(version: 7))
      end

      for project <-
            Marskal.Repo.all(
              from p in Marskal.Projects.Project,
                where: p.user_id == ^user.id and p.title == "Kitchen reno"
            ) do
        {:ok, _} =
          Marskal.Tags.tag_project(user, project.id, errands.id, Ecto.UUID.generate(version: 7))
      end
    end

    :ok
  end

  # mts's sections (ADR 0041): a board whose columns hold a Done and a
  # Dropped task, and a list with an empty heading.
  def sections!(user) do
    if none?(Marskal.Sections.Section, user) do
      project = fn title ->
        Marskal.Repo.one(
          from p in Marskal.Projects.Project,
            where: p.user_id == ^user.id and p.title == ^title and is_nil(p.discarded_at),
            limit: 1
        )
      end

      if website = project.("Launch website") do
        sections!(user, website, :board, [
          {"Design", ["Draft homepage copy", "Commission a mascot"]},
          {"Build", ["Set up analytics"]},
          {"Launch", ["Buy the domain"]}
        ])
      end

      if reno = project.("Kitchen reno") do
        {:ok, _} =
          Marskal.Tasks.create_task(
            user,
            %{"title" => "Choose a countertop", "project_id" => reno.id},
            Ecto.UUID.generate(version: 7)
          )

        sections!(user, reno, :list, [
          {"Quotes", ["Get three cabinet quotes"]},
          {"Order", ["Choose a countertop"]},
          {"Install", []}
        ])
      end
    end

    :ok
  end

  # Set on every run, so a session that changed them gets them back.
  def preferences!(user, attrs) do
    {:ok, _} = Marskal.Accounts.update_preferences(user, attrs, Ecto.UUID.generate(version: 7))
  end

  def tasks!(user, rows) do
    already? =
      Marskal.Repo.exists?(
        from t in Marskal.Tasks.Task,
          where: t.user_id == ^user.id
      )

    unless already? do
      Enum.each(rows, fn row -> insert!(user, row) end)
    end
  end

  def structure!(user) do
    if Marskal.Repo.exists?(
         from f in Marskal.ProjectFolders.ProjectFolder,
           where: f.user_id == ^user.id
       ) do
      :ok
    else
      work = folder!(user, "Work")
      client_a = folder!(user, "Client A", work.id)
      folder!(user, "Internal", work.id)
      home = folder!(user, "Home")
      folder!(user, "Side projects")
      archive = folder!(user, "Old archive")
      Marskal.ProjectFolders.drop_folder(user, archive.id, Ecto.UUID.generate())

      website = project!(user, "Launch website", client_a.id, "Public marketing site.")

      review =
        project!(user, "Quarterly review", work.id, "Collect numbers, write the one-pager.")

      reno = project!(user, "Kitchen reno", home.id, "Cabinets and countertop only.")
      project!(user, "Plan vacation", nil, "Unfiled on purpose.")
      done = project!(user, "Finish onboarding", nil, "Welcome email shipped.")
      Marskal.Projects.complete_project(user, done.id, Ecto.UUID.generate())

      abandoned =
        project!(
          user,
          "Abandoned blog",
          archive.id,
          "Parked. The folder is dropped; the project remains."
        )

      Marskal.Projects.drop_project(user, abandoned.id, Ecto.UUID.generate())

      task!(user, "Draft homepage copy", website.id)
      task!(user, "Set up analytics", website.id)
      bought = task!(user, "Buy the domain", website.id)
      Marskal.Tasks.complete_task(user, bought.id, Ecto.UUID.generate())
      mascot = task!(user, "Commission a mascot", website.id)
      Marskal.Tasks.drop_task(user, mascot.id, Ecto.UUID.generate())
      task!(user, "Collect last quarter's metrics", review.id)
      task!(user, "Get three cabinet quotes", reno.id)
      vacation = Marskal.Projects.get_project(user, project_id_by_title(user, "Plan vacation"))
      task!(user, "Pick travel dates", vacation.id)
    end
  end

  defp folder!(user, name, parent_id \\ nil) do
    {:ok, folder} =
      Marskal.ProjectFolders.create_folder(
        user,
        %{"name" => name, "parent_id" => parent_id},
        Ecto.UUID.generate()
      )

    folder
  end

  defp project!(user, title, folder_id, notes) do
    {:ok, project} =
      Marskal.Projects.create_project(
        user,
        %{"title" => title, "notes" => notes, "project_folder_id" => folder_id},
        Ecto.UUID.generate()
      )

    project
  end

  defp task!(user, title, project_id) do
    {:ok, task} =
      Marskal.Tasks.create_task(
        user,
        %{"title" => title, "project_id" => project_id},
        Ecto.UUID.generate()
      )

    task
  end

  defp project_id_by_title(user, title) do
    Marskal.Repo.get_by!(Marskal.Projects.Project, user_id: user.id, title: title).id
  end

  defp insert!(user, {title, notes, days_ago, placement}) do
    command = Ecto.UUID.generate()
    {:ok, task} = Marskal.Tasks.create_task(user, %{title: title, notes: notes}, command)

    task =
      case placement do
        :inbox ->
          task

        :open ->
          {:ok, task} = Marskal.Tasks.move_task(user, task.id, :none, Ecto.UUID.generate())
          task

        :done ->
          {:ok, task} = Marskal.Tasks.move_task(user, task.id, :none, Ecto.UUID.generate())
          {:ok, task} = Marskal.Tasks.complete_task(user, task.id, Ecto.UUID.generate())
          task

        :dropped ->
          {:ok, task} = Marskal.Tasks.drop_task(user, task.id, Ecto.UUID.generate())
          task
      end

    at = DateTime.utc_now(:second) |> DateTime.add(-days_ago * 86_400, :second)

    task
    |> Ecto.Changeset.change(%{inserted_at: at, updated_at: at})
    |> Marskal.Repo.update!()
  end
end

Code.require_file("seeds/edb.exs", __DIR__)

dev = Marskal.DevSeed.user!("mts@marskal.test", "Marie-Thérèse Scheuner-Mäder", true, password)

other =
  Marskal.DevSeed.user!("kvp@marskal.test", "Karl-Viggo von und zu Pappenheim", false, password)

Marskal.DevSeed.preferences!(dev, %{locale: "en-DK", home_view: :agenda, keymap: :vim})
Marskal.DevSeed.structure!(dev)

Marskal.DevSeed.tasks!(dev, [
  {"Buy milk", "From the corner shop.", 1, :inbox},
  {"Call the dentist", nil, 2, :inbox},
  {"Diagnose the weird car noise", "Only when turning left.", 3, :inbox},
  {"Review folder breadcrumbs against ADR 0009", nil, 5, :open},
  {"Sketch a weekly review checklist", nil, 7, :open},
  {"Finish Rails auth", nil, 45, :done},
  {"Evaluate a third note-taking app", nil, 50, :dropped}
])

Marskal.DevSeed.tags!(dev)
Marskal.DevSeed.sections!(dev)

Marskal.DevSeed.tasks!(other, [
  {"Secret task", nil, 16, :open}
])

edb = Marskal.DevSeed.user!("edb@marskal.test", "Evald Daugård Berthelsen", false, password)

Marskal.DevSeed.preferences!(edb, %{
  locale: "da",
  timezone: "Europe/Copenhagen",
  week_start: 1,
  home_view: :agenda,
  keymap: :vim,
  default_review_interval: "P14D"
})

edb_status = Marskal.DevSeed.Edb.seed!(edb)
edb_counts = Marskal.DevSeed.Edb.counts(edb)

IO.puts("Sample accounts (password: #{password}):")
IO.puts("  #{dev.email}  — superuser")
IO.puts("  #{other.email} — second user")

edb_note = if edb_status == :skipped, do: "already loaded", else: "loaded"

IO.puts(
  "  #{edb.email} — Danish fixture (#{edb_note}: " <>
    "#{edb_counts.projects} projects, #{edb_counts.tasks} tasks, " <>
    "#{edb_counts.tags} tags, #{edb_counts.sections} sections, #{edb_counts.series} series)"
)
