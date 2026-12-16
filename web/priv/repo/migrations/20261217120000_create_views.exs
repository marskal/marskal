defmodule Marskal.Repo.Migrations.CreateViews do
  use Ecto.Migration

  # ADR 0044: a view is a stored rule plus a layout, with sections and
  # placements of its own on a board. A tag points at its own view. The
  # composite keys keep every row in one user, and a placement's section in
  # the placement's view.
  def up do
    execute """
    CREATE TABLE views (
      id uuid PRIMARY KEY DEFAULT uuidv7(),
      user_id uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
      name text CHECK (name <> ''),
      rule jsonb NOT NULL,
      layout text NOT NULL DEFAULT 'list'
        CONSTRAINT views_layout CHECK (layout IN ('list', 'board')),
      rank text COLLATE "C" NOT NULL,
      discarded_at timestamp(0),
      inserted_at timestamp(0) NOT NULL,
      updated_at timestamp(0) NOT NULL,
      CONSTRAINT views_id_user_id_key UNIQUE (id, user_id)
    )
    """

    execute "CREATE INDEX views_user_id_index ON views (user_id)"

    execute """
    CREATE TABLE view_sections (
      id uuid PRIMARY KEY DEFAULT uuidv7(),
      user_id uuid NOT NULL,
      view_id uuid NOT NULL,
      name text NOT NULL CHECK (name <> ''),
      rank text COLLATE "C" NOT NULL,
      discarded_at timestamp(0),
      inserted_at timestamp(0) NOT NULL,
      updated_at timestamp(0) NOT NULL,
      CONSTRAINT view_sections_id_view_id_key UNIQUE (id, view_id),
      CONSTRAINT view_sections_view_id_fkey
        FOREIGN KEY (view_id, user_id) REFERENCES views (id, user_id) ON DELETE CASCADE
    )
    """

    execute """
    CREATE INDEX view_sections_view_id_rank_index
      ON view_sections (view_id, rank) WHERE discarded_at IS NULL
    """

    execute "CREATE INDEX view_sections_user_id_index ON view_sections (user_id)"

    execute """
    CREATE TABLE view_placements (
      id uuid PRIMARY KEY,
      user_id uuid NOT NULL,
      view_id uuid NOT NULL,
      task_id uuid NOT NULL,
      section_id uuid,
      rank text COLLATE "C" NOT NULL,
      discarded_at timestamp(0),
      inserted_at timestamp(0) NOT NULL,
      updated_at timestamp(0) NOT NULL,
      CONSTRAINT view_placements_view_id_task_id_key UNIQUE (view_id, task_id),
      CONSTRAINT view_placements_view_id_fkey
        FOREIGN KEY (view_id, user_id) REFERENCES views (id, user_id) ON DELETE CASCADE,
      CONSTRAINT view_placements_task_id_fkey
        FOREIGN KEY (task_id, user_id) REFERENCES tasks (id, user_id) ON DELETE CASCADE,
      CONSTRAINT view_placements_section_id_fkey
        FOREIGN KEY (section_id, view_id) REFERENCES view_sections (id, view_id)
    )
    """

    execute "CREATE INDEX view_placements_task_id_index ON view_placements (task_id)"

    execute """
    CREATE INDEX view_placements_section_id_index
      ON view_placements (section_id) WHERE section_id IS NOT NULL
    """

    execute "CREATE INDEX view_placements_user_id_index ON view_placements (user_id)"

    execute """
    ALTER TABLE tags
      ADD COLUMN view_id uuid,
      ADD CONSTRAINT tags_view_id_key UNIQUE (view_id),
      ADD CONSTRAINT tags_view_id_fkey
        FOREIGN KEY (view_id, user_id) REFERENCES views (id, user_id)
    """
  end

  def down do
    execute """
    ALTER TABLE tags
      DROP CONSTRAINT tags_view_id_fkey,
      DROP CONSTRAINT tags_view_id_key,
      DROP COLUMN view_id
    """

    execute "DROP TABLE view_placements"
    execute "DROP TABLE view_sections"
    execute "DROP TABLE views"
  end
end
