defmodule Marskal.Sections.Section do
  @moduledoc """
  A named stage in one project (ADR 0041). A project's root tasks may be
  filed in one; the project page shows them as headings or board columns.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @name_max 200

  @primary_key {:id, Ecto.UUID, autogenerate: false, read_after_writes: true}
  @foreign_key_type Ecto.UUID

  schema "sections" do
    field :name, :string
    field :rank, :string
    field :discarded_at, :utc_datetime

    belongs_to :user, Marskal.Accounts.User
    belongs_to :project, Marskal.Projects.Project

    timestamps(type: :utc_datetime)
  end

  @doc """
  The fields a client may write, by op (ADR 0019). Any other field rejects
  the command. A patch of `discarded_at` is a delete.
  """
  def client_fields(:insert), do: ~w(name project_id rank)
  def client_fields(:patch), do: ~w(name rank discarded_at)

  def name_max, do: @name_max

  @doc "A new section. `Marskal.Sections` gives it a rank when none is given."
  def create_changeset(section, user, attrs) do
    section
    |> cast(attrs, [:id, :name, :project_id, :rank])
    |> normalize_name()
    |> validate_required([:name, :project_id])
    |> validate_length(:name, max: @name_max)
    |> validate_rank()
    |> put_change(:user_id, user.id)
    |> foreign_key_constraint(:project_id,
      name: :sections_project_id_fkey,
      message: "must belong to you"
    )
  end

  @doc "Any of name and rank. A section stays in its project."
  def update_changeset(section, attrs) do
    section
    |> cast(attrs, [:name, :rank])
    |> normalize_name()
    |> validate_required([:name, :rank])
    |> validate_length(:name, max: @name_max)
    |> validate_rank()
  end

  def discard_changeset(section), do: Marskal.Dates.discard(section)

  # Trimmed and in NFC, as tag names are (ADR 0005).
  defp normalize_name(changeset) do
    update_change(changeset, :name, fn
      name when is_binary(name) -> name |> String.trim() |> String.normalize(:nfc)
      name -> name
    end)
  end

  defp validate_rank(changeset) do
    validate_change(changeset, :rank, fn :rank, rank ->
      if Marskal.Rank.valid?(rank), do: [], else: [rank: "is not a valid rank"]
    end)
  end
end
