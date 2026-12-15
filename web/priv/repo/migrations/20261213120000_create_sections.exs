defmodule Marskal.Repo.Migrations.CreateSections do
  use Ecto.Migration

  # ADR 0041: a project's layout, its sections, and the section a root task
  # is filed in. The composite key keeps a task's section in the task's
  # project; the check keeps sections to a project's root tasks.
  def up do
    execute """
    ALTER TABLE projects
      ADD COLUMN layout text NOT NULL DEFAULT 'list',
      ADD CONSTRAINT projects_layout CHECK (layout IN ('list', 'board'))
    """

    execute """
    CREATE TABLE sections (
      id uuid PRIMARY KEY DEFAULT uuidv7(),
      user_id uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
      project_id uuid NOT NULL,
      name text NOT NULL CHECK (name <> ''),
      rank text COLLATE "C" NOT NULL,
      discarded_at timestamp(0),
      inserted_at timestamp(0) NOT NULL,
      updated_at timestamp(0) NOT NULL,
      CONSTRAINT sections_id_project_id_key UNIQUE (id, project_id),
      CONSTRAINT sections_project_id_fkey
        FOREIGN KEY (project_id, user_id) REFERENCES projects (id, user_id)
    )
    """

    execute """
    CREATE INDEX sections_project_id_rank_index
      ON sections (project_id, rank) WHERE discarded_at IS NULL
    """

    execute "CREATE INDEX sections_user_id_index ON sections (user_id)"

    execute """
    ALTER TABLE tasks
      ADD COLUMN section_id uuid,
      ADD CONSTRAINT tasks_section_root
        CHECK (section_id IS NULL OR (parent_id IS NULL AND project_id IS NOT NULL)),
      ADD CONSTRAINT tasks_section_id_fkey
        FOREIGN KEY (section_id, project_id) REFERENCES sections (id, project_id)
    """

    execute """
    CREATE INDEX tasks_section_id_index
      ON tasks (section_id) WHERE section_id IS NOT NULL
    """
  end

  def down do
    execute "DROP INDEX tasks_section_id_index"

    execute """
    ALTER TABLE tasks
      DROP CONSTRAINT tasks_section_id_fkey,
      DROP CONSTRAINT tasks_section_root,
      DROP COLUMN section_id
    """

    execute "DROP TABLE sections"

    execute """
    ALTER TABLE projects
      DROP CONSTRAINT projects_layout,
      DROP COLUMN layout
    """
  end
end
