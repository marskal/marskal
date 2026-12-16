defmodule Marskal.Perspectives.Perspective do
  @moduledoc """
  A stored rule plus a layout (ADR 0044). The rule decides which tasks
  the perspective shows; on a board, the perspective's sections and placements decide
  where each card sits. A tag's own perspective has no name, and the tag points
  at it through `tags.perspective_id`.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @layouts ~w(list board)
  @name_max 200

  @primary_key {:id, Ecto.UUID, autogenerate: false, read_after_writes: true}
  @foreign_key_type Ecto.UUID

  schema "perspectives" do
    field :name, :string
    field :rule, :map
    field :layout, :string, default: "list"
    field :rank, :string
    field :discarded_at, :utc_datetime

    belongs_to :user, Marskal.Accounts.User

    timestamps(type: :utc_datetime)
  end

  @doc """
  The fields a client may write, by op (ADR 0019). Any other field rejects
  the command. A patch of `discarded_at` is a delete.
  """
  def client_fields(:insert), do: ~w(name rule layout rank)
  def client_fields(:patch), do: ~w(name rule layout rank discarded_at)

  def layouts, do: @layouts
  def name_max, do: @name_max

  @doc """
  A new perspective. The rule must already be parsed (`Marskal.Perspectives.Rule`);
  `Marskal.Perspectives` gives the perspective a rank when none is given.
  """
  def create_changeset(perspective, user, attrs) do
    perspective
    |> cast(attrs, [:id, :name, :rule, :layout, :rank])
    |> common()
    |> put_change(:user_id, user.id)
  end

  @doc "Any of name, rule, layout, and rank."
  def update_changeset(perspective, attrs) do
    perspective
    |> cast(attrs, [:name, :rule, :layout, :rank])
    |> common()
    |> validate_required([:rank])
  end

  def discard_changeset(perspective), do: Marskal.Dates.discard(perspective)

  defp common(changeset) do
    changeset
    |> update_change(:name, &normalize_name/1)
    |> validate_required([:rule, :layout])
    |> validate_length(:name, max: @name_max)
    |> validate_inclusion(:layout, @layouts)
    |> validate_rank()
  end

  # Trimmed and in NFC, as tag names are (ADR 0005). A blank name is none.
  defp normalize_name(name) when is_binary(name) do
    case name |> String.trim() |> String.normalize(:nfc) do
      "" -> nil
      name -> name
    end
  end

  defp normalize_name(name), do: name

  defp validate_rank(changeset) do
    validate_change(changeset, :rank, fn :rank, rank ->
      if Marskal.Rank.valid?(rank), do: [], else: [rank: "is not a valid rank"]
    end)
  end
end
