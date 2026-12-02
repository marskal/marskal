defmodule Marskal.Timestamptz do
  @moduledoc """
  A moment, as `:utc_datetime`, cast in SQL to `timestamptz`.

  For `type/2` in queries that have no schema field to go by, such as
  the `task_dates` CTE. `type(x, :utc_datetime)` writes `x::timestamp`,
  a clock time without a zone, which Postgres reads in the session's zone
  when it meets a `timestamptz`, so the result would move with the
  server's `TimeZone`. This one does not.
  """

  use Ecto.Type

  def type, do: :timestamptz

  def cast(value), do: Ecto.Type.cast(:utc_datetime, value)
  def load(value), do: Ecto.Type.load(:utc_datetime, value)
  def dump(value), do: Ecto.Type.dump(:utc_datetime, value)
end
