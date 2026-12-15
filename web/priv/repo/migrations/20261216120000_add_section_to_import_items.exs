defmodule Marskal.Repo.Migrations.AddSectionToImportItems do
  use Ecto.Migration

  # ADR 0013: an import maps a source's sections too (ADR 0041).
  def up do
    execute "ALTER TYPE import_item_kind ADD VALUE IF NOT EXISTS 'section'"
    execute "ALTER TABLE import_items ADD COLUMN section_id uuid REFERENCES sections(id)"
  end

  def down do
    # Postgres cannot drop an enum value; 'section' stays on import_item_kind.
    execute "ALTER TABLE import_items DROP COLUMN section_id"
  end
end
