defmodule Marskal.Repo.Migrations.CreatePerspectives do
  use Ecto.Migration

  # ADR 0044: a perspective is a stored rule plus a layout, with sections and
  # placements of its own on a board. A tag points at its own perspective. The
  # composite keys keep every row in one user, and a placement's section in
  # the placement's perspective.
  def up do
    execute """
    CREATE TABLE perspectives (
      id uuid PRIMARY KEY DEFAULT uuidv7(),
      user_id uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
      name text CHECK (name <> ''),
      rule jsonb NOT NULL,
      layout text NOT NULL DEFAULT 'list'
        CONSTRAINT perspectives_layout CHECK (layout IN ('list', 'board')),
      rank text COLLATE "C" NOT NULL,
      discarded_at timestamp(0),
      inserted_at timestamp(0) NOT NULL,
      updated_at timestamp(0) NOT NULL,
      CONSTRAINT perspectives_id_user_id_key UNIQUE (id, user_id)
    )
    """

    execute "CREATE INDEX perspectives_user_id_index ON perspectives (user_id)"

    execute """
    CREATE TABLE perspective_sections (
      id uuid PRIMARY KEY DEFAULT uuidv7(),
      user_id uuid NOT NULL,
      perspective_id uuid NOT NULL,
      name text NOT NULL CHECK (name <> ''),
      rank text COLLATE "C" NOT NULL,
      discarded_at timestamp(0),
      inserted_at timestamp(0) NOT NULL,
      updated_at timestamp(0) NOT NULL,
      CONSTRAINT perspective_sections_id_perspective_id_key UNIQUE (id, perspective_id),
      CONSTRAINT perspective_sections_perspective_id_fkey
        FOREIGN KEY (perspective_id, user_id) REFERENCES perspectives (id, user_id) ON DELETE CASCADE
    )
    """

    execute """
    CREATE INDEX perspective_sections_perspective_id_rank_index
      ON perspective_sections (perspective_id, rank) WHERE discarded_at IS NULL
    """

    execute "CREATE INDEX perspective_sections_user_id_index ON perspective_sections (user_id)"

    execute """
    CREATE TABLE perspective_placements (
      id uuid PRIMARY KEY,
      user_id uuid NOT NULL,
      perspective_id uuid NOT NULL,
      task_id uuid NOT NULL,
      section_id uuid,
      rank text COLLATE "C" NOT NULL,
      discarded_at timestamp(0),
      inserted_at timestamp(0) NOT NULL,
      updated_at timestamp(0) NOT NULL,
      CONSTRAINT perspective_placements_perspective_id_task_id_key UNIQUE (perspective_id, task_id),
      CONSTRAINT perspective_placements_perspective_id_fkey
        FOREIGN KEY (perspective_id, user_id) REFERENCES perspectives (id, user_id) ON DELETE CASCADE,
      CONSTRAINT perspective_placements_task_id_fkey
        FOREIGN KEY (task_id, user_id) REFERENCES tasks (id, user_id) ON DELETE CASCADE,
      CONSTRAINT perspective_placements_section_id_fkey
        FOREIGN KEY (section_id, perspective_id) REFERENCES perspective_sections (id, perspective_id)
    )
    """

    execute "CREATE INDEX perspective_placements_task_id_index ON perspective_placements (task_id)"

    execute """
    CREATE INDEX perspective_placements_section_id_index
      ON perspective_placements (section_id) WHERE section_id IS NOT NULL
    """

    execute "CREATE INDEX perspective_placements_user_id_index ON perspective_placements (user_id)"

    execute """
    ALTER TABLE tags
      ADD COLUMN perspective_id uuid,
      ADD CONSTRAINT tags_perspective_id_key UNIQUE (perspective_id),
      ADD CONSTRAINT tags_perspective_id_fkey
        FOREIGN KEY (perspective_id, user_id) REFERENCES perspectives (id, user_id)
    """
  end

  def down do
    execute """
    ALTER TABLE tags
      DROP CONSTRAINT tags_perspective_id_fkey,
      DROP CONSTRAINT tags_perspective_id_key,
      DROP COLUMN perspective_id
    """

    execute "DROP TABLE perspective_placements"
    execute "DROP TABLE perspective_sections"
    execute "DROP TABLE perspectives"
  end
end
