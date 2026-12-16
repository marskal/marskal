defmodule Marskal.Views.Section do
  @moduledoc """
  A named, ordered column on a view's board (ADR 0044). It behaves as a
  project's section does (ADR 0041); a placement files a card in one.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: false, read_after_writes: true}
  @foreign_key_type Ecto.UUID

  schema "view_sections" do
    field :name, :string
    field :rank, :string
    field :discarded_at, :utc_datetime

    belongs_to :user, Marskal.Accounts.User
    belongs_to :view, Marskal.Views.View

    timestamps(type: :utc_datetime)
  end

  @doc """
  The fields a client may write, by op (ADR 0019). Any other field rejects
  the command. A patch of `discarded_at` is a delete.
  """
  def client_fields(:insert), do: ~w(name view_id rank)
  def client_fields(:patch), do: ~w(name rank discarded_at)

  @doc "A new section. `Marskal.Views` gives it a rank when none is given."
  def create_changeset(section, user, attrs) do
    section
    |> cast(attrs, [:id, :name, :view_id, :rank])
    |> common()
    |> validate_required([:view_id])
    |> put_change(:user_id, user.id)
    |> foreign_key_constraint(:view_id,
      name: :view_sections_view_id_fkey,
      message: "must belong to you"
    )
  end

  @doc "Any of name and rank. A section stays in its view."
  def update_changeset(section, attrs) do
    section
    |> cast(attrs, [:name, :rank])
    |> common()
    |> validate_required([:rank])
  end

  def discard_changeset(section), do: Marskal.Dates.discard(section)

  defp common(changeset) do
    changeset
    |> update_change(:name, fn
      name when is_binary(name) -> name |> String.trim() |> String.normalize(:nfc)
      name -> name
    end)
    |> validate_required([:name])
    |> validate_length(:name, max: Marskal.Sections.Section.name_max())
    |> validate_change(:rank, fn :rank, rank ->
      if Marskal.Rank.valid?(rank), do: [], else: [rank: "is not a valid rank"]
    end)
  end
end
