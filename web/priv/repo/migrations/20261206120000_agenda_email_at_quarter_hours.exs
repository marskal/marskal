defmodule Marskal.Repo.Migrations.AgendaEmailAtQuarterHours do
  use Ecto.Migration

  # ADR 0042. The agenda email's send time is on a quarter hour, so the
  # job that sends it runs four times an hour. A time already chosen is
  # moved back to the quarter it falls in.
  def up do
    execute """
    ALTER TABLE user_preferences
      DROP CONSTRAINT user_preferences_agenda_email_at
    """

    execute """
    UPDATE user_preferences
      SET agenda_email_at = date_trunc('hour', agenda_email_at)
        + make_interval(mins => (extract(minute FROM agenda_email_at)::int / 15) * 15)
      WHERE extract(minute FROM agenda_email_at)::int % 15 <> 0
    """

    execute """
    ALTER TABLE user_preferences
      ADD CONSTRAINT user_preferences_agenda_email_at
        CHECK (extract(second FROM agenda_email_at) = 0
          AND extract(minute FROM agenda_email_at)::int % 15 = 0)
    """
  end

  def down do
    execute """
    ALTER TABLE user_preferences
      DROP CONSTRAINT user_preferences_agenda_email_at,
      ADD CONSTRAINT user_preferences_agenda_email_at
        CHECK (extract(second FROM agenda_email_at) = 0)
    """
  end
end
