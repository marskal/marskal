defmodule Marskal.Repo.Migrations.AddAgendaEmailToUserPreferences do
  use Ecto.Migration

  # ADR 0042. The daily agenda email is opt-in, sent at a time of day on
  # the user's clock, in whole minutes.
  def up do
    execute """
    ALTER TABLE user_preferences
      ADD COLUMN agenda_email boolean NOT NULL DEFAULT false,
      ADD COLUMN agenda_email_at time(0) NOT NULL DEFAULT '07:00'
      CONSTRAINT user_preferences_agenda_email_at
        CHECK (extract(second FROM agenda_email_at) = 0)
    """
  end

  def down do
    execute """
    ALTER TABLE user_preferences
      DROP COLUMN agenda_email_at,
      DROP COLUMN agenda_email
    """
  end
end
