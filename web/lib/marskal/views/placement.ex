defmodule Marskal.Views.Placement do
  @moduledoc """
  Where a card sits on a view's board (ADR 0044): its section, or the
  backlog for none, and its rank in the view. One row per (view, task),
  written the first time the card is moved, never because a task matches.
  A placement whose task stops matching is kept and used again if it
  matches again.
  """

  use Ecto.Schema
  import Ecto.Changeset

  # A made-up constant fixed by ADR 0044. Every client hashes with it, so
  # changing it would rename every placement.
  @namespace "a5c0ffee-0044-5000-8000-000000000044"

  @primary_key {:id, Ecto.UUID, autogenerate: false}
  @foreign_key_type Ecto.UUID

  schema "view_placements" do
    field :rank, :string
    field :discarded_at, :utc_datetime

    belongs_to :user, Marskal.Accounts.User
    belongs_to :view, Marskal.Views.View
    belongs_to :task, Marskal.Tasks.Task
    belongs_to :section, Marskal.Views.Section

    timestamps(type: :utc_datetime)
  end

  @doc """
  The fields a client may write, by op (ADR 0019). Any other field rejects
  the command.
  """
  def client_fields(:insert), do: ~w(view_id task_id section_id rank)
  def client_fields(:patch), do: ~w(section_id rank)

  @doc "The placement id for a view and a task: v5 of the pair."
  def id(view_id, task_id) do
    Marskal.Uuid.v5(@namespace, "#{String.downcase(view_id)}|#{String.downcase(task_id)}")
  end

  @doc "A new placement, with the pair's id."
  def create_changeset(user, attrs) do
    %__MODULE__{}
    |> cast(attrs, [:view_id, :task_id, :section_id, :rank])
    |> validate_required([:view_id, :task_id, :rank])
    |> validate_rank()
    |> put_change(:user_id, user.id)
    |> then(fn changeset ->
      view_id = get_field(changeset, :view_id)
      task_id = get_field(changeset, :task_id)
      if view_id && task_id, do: put_change(changeset, :id, id(view_id, task_id)), else: changeset
    end)
  end

  @doc "A move: the section, the rank, or both."
  def update_changeset(placement, attrs) do
    placement
    |> cast(attrs, [:section_id, :rank])
    |> validate_required([:rank])
    |> validate_rank()
  end

  def discard_changeset(placement), do: Marskal.Dates.discard(placement)

  defp validate_rank(changeset) do
    validate_change(changeset, :rank, fn :rank, rank ->
      if Marskal.Rank.valid?(rank), do: [], else: [rank: "is not a valid rank"]
    end)
  end
end
