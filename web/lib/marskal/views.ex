defmodule Marskal.Views do
  @moduledoc """
  Views, their sections, and placements (ADR 0044).

  A view is a stored rule plus a layout. The rule decides which tasks it
  shows (`Marskal.Views.Rule`); on a board, the view's sections and the
  placements of moved cards decide where each card sits. A tag board is a
  view a tag points at through `tags.view_id`; the views themselves name
  tags only inside their rule.
  """

  import Ecto.Query
  alias Marskal.Accounts.User
  alias Marskal.Changes
  alias Marskal.Rank
  alias Marskal.Repo
  alias Marskal.Tags
  alias Marskal.Tags.Tag
  alias Marskal.Tasks
  alias Marskal.Tasks.Task
  alias Marskal.Views.Placement
  alias Marskal.Views.Rule
  alias Marskal.Views.Section
  alias Marskal.Views.View

  @max_sections 50

  @doc "The most live sections one view may have."
  def max_sections, do: @max_sections

  ## Views

  @doc "A live view the user owns."
  def get_view(%User{} = user, id) do
    case Repo.get_owned(View, user, id) do
      %View{discarded_at: nil} = view -> view
      _ -> nil
    end
  end

  @doc "The tag's own view, while both are live."
  def tag_view(_user, %Tag{view_id: nil}), do: nil
  def tag_view(%User{} = user, %Tag{view_id: id}), do: get_view(user, id)

  @doc """
  A new view, last among the user's unless it is given a rank. The rule
  must parse, and every id it names must be one of the user's live tags,
  or one merged into a live tag.
  """
  def create_view(%User{} = user, attrs, command_id) when is_map(attrs) do
    Changes.apply(user, command_id, "view", fn -> insert_view(user, attrs) end)
  end

  defp insert_view(user, attrs) do
    changeset =
      %View{}
      |> View.create_changeset(user, attrs)
      |> validate_rule(user)
      |> put_new_rank(user)

    insert(changeset)
  end

  # An insert in the shape `Changes.apply/4` expects.
  defp insert(changeset) do
    case Repo.insert(changeset) do
      {:ok, record} -> {:ok, record, changeset}
      {:error, changeset} -> {:error, changeset}
    end
  end

  @doc """
  Patch any of name, rule, layout, and rank. A tag's own view keeps its
  rule.
  """
  def update_view(%User{} = user, id, attrs, command_id) when is_map(attrs) do
    Changes.apply(user, command_id, "view", fn ->
      case get_view(user, id) do
        nil ->
          {:error, :not_found}

        view ->
          view
          |> View.update_changeset(attrs)
          |> validate_rule(user)
          |> keep_tag_rule(user, view)
          |> Changes.commit()
      end
    end)
  end

  @doc """
  Discards the view, its sections, and its placements, and unlinks a tag
  that points at it. Each row gets its own change under a command id
  derived from this one.
  """
  def delete_view(%User{} = user, id, command_id) do
    Changes.apply(user, command_id, "view", fn ->
      case get_view(user, id) do
        nil -> {:error, :not_found}
        view -> discard_view(user, command_id, view)
      end
    end)
  end

  @doc false
  # For `Marskal.Tags`, inside a command of its own.
  def discard_view(user, command_id, %View{} = view) do
    for tag <- Repo.all(from t in Tag, where: t.view_id == ^view.id) do
      Changes.cascade(user, command_id, "tag", tag.id, fn ->
        changeset = Ecto.Changeset.change(tag, view_id: nil)
        {:ok, Repo.update!(changeset), changeset}
      end)
    end

    for placement <- live(Placement, view.id) do
      Changes.cascade(user, command_id, "view_placement", placement.id, fn ->
        discard(placement, &Placement.discard_changeset/1)
      end)
    end

    for section <- live(Section, view.id) do
      Changes.cascade(user, command_id, "view_section", section.id, fn ->
        discard(section, &Section.discard_changeset/1)
      end)
    end

    discard(view, &View.discard_changeset/1)
  end

  defp live(schema, view_id) do
    schema
    |> where([r], r.view_id == ^view_id and is_nil(r.discarded_at))
    |> order_by([r], asc: r.id)
    |> Repo.all()
  end

  defp discard(record, changeset_fun) do
    changeset = changeset_fun.(record)
    {:ok, Repo.update!(changeset), changeset}
  end

  @doc """
  Draws a tag as a list or a board. The first time, this creates the
  tag's own view, with the rule `{"tag": id}`, and points the tag at it,
  in one command. After that it patches the view's layout.
  """
  def set_tag_layout(%User{} = user, tag_id, layout, command_id) do
    case Tags.get_tag(user, tag_id) do
      nil -> {:error, :not_found}
      tag -> set_layout(user, tag, tag_view(user, tag), layout, command_id)
    end
  end

  defp set_layout(user, _tag, %View{} = view, layout, command_id),
    do: update_view(user, view.id, %{layout: layout}, command_id)

  defp set_layout(user, tag, nil, layout, command_id) do
    Changes.apply(user, command_id, "view", fn ->
      create_tag_view(user, tag, layout, command_id)
    end)
  end

  defp create_tag_view(user, tag, layout, command_id) do
    with {:ok, view, changeset} <- insert_view(user, %{rule: %{"tag" => tag.id}, layout: layout}) do
      Changes.cascade(user, command_id, "tag", tag.id, fn ->
        tag |> Ecto.Changeset.change(view_id: view.id) |> Changes.commit()
      end)

      {:ok, view, changeset}
    end
  end

  @doc """
  The view a tag's view is moved to when `duplicate` is merged into
  `target` (ADR 0044): the target takes the duplicate's view when it has
  none; when both have one, the duplicate's is discarded. Called from
  `Marskal.Tags` inside the merge's command.
  """
  def merge_tag_view(user, command_id, %Tag{} = duplicate, %Tag{} = target) do
    case {tag_view(user, duplicate), tag_view(user, target)} do
      {nil, _} ->
        :ok

      {view, nil} ->
        Changes.cascade(user, command_id, "tag", duplicate.id, fn ->
          duplicate |> Ecto.Changeset.change(view_id: nil) |> Changes.commit()
        end)

        Changes.cascade(user, command_id, "tag", target.id, fn ->
          target |> Ecto.Changeset.change(view_id: view.id) |> Changes.commit()
        end)

        :ok

      {view, _kept} ->
        Changes.cascade(user, command_id, "view", view.id, fn ->
          discard_view(user, command_id, view)
        end)

        :ok
    end
  end

  # The rule is parsed, and each tag it names must stand for a live tag of
  # the user's.
  defp validate_rule(changeset, user) do
    case Ecto.Changeset.fetch_change(changeset, :rule) do
      {:ok, rule} when is_map(rule) ->
        with {:ok, rule} <- Rule.parse(rule),
             :ok <- owned_ids(user, rule) do
          Ecto.Changeset.put_change(changeset, :rule, rule)
        else
          {:error, reason} -> Ecto.Changeset.add_error(changeset, :rule, rule_error(reason))
        end

      _ ->
        changeset
    end
  end

  defp owned_ids(user, rule) do
    if Enum.all?(Rule.ids(rule).tag, &Tags.resolve_tag(user, &1)),
      do: :ok,
      else: {:error, :not_owned}
  end

  defp rule_error(:unknown_operator), do: "uses an operator this version does not know"
  defp rule_error(:rule_too_large), do: "is too large"
  defp rule_error(:not_owned), do: "must name your own tags"
  defp rule_error(_reason), do: "is invalid"

  defp keep_tag_rule(changeset, user, view) do
    if Ecto.Changeset.changed?(changeset, :rule) and
         Repo.exists?(from t in Tag, where: t.view_id == ^view.id and t.user_id == ^user.id),
       do: Ecto.Changeset.add_error(changeset, :rule, "cannot change on a tag's board"),
       else: changeset
  end

  defp put_new_rank(%Ecto.Changeset{valid?: false} = changeset, _user), do: changeset

  defp put_new_rank(changeset, user) do
    if Ecto.Changeset.get_field(changeset, :rank) do
      changeset
    else
      last =
        View
        |> where([v], v.user_id == ^user.id and is_nil(v.discarded_at))
        |> select([v], max(v.rank))
        |> Repo.one()

      Ecto.Changeset.put_change(changeset, :rank, Rank.between(last, nil))
    end
  end

  ## Reading

  @doc """
  The user's tasks the view's rule matches, live and of any state, oldest
  first. The rule is resolved through merged tags first. Visibility
  (state, deferred, unavailable) is the caller's.
  """
  def matching_query(%User{} = user, %View{rule: rule}, tree \\ nil) do
    tree = tree || Tags.tree(user)
    rule = Rule.resolve(rule, &resolved_tag_id(user, &1))

    Task
    |> where([t], t.user_id == ^user.id and is_nil(t.discarded_at))
    |> where(^Rule.where(rule, user, tree))
    |> order_by([t], asc: t.inserted_at, asc: t.id)
  end

  defp resolved_tag_id(user, id) do
    case Tags.resolve_tag(user, id) do
      %Tag{id: id} -> id
      nil -> nil
    end
  end

  @doc "The view's live placements, keyed by task id."
  def placements(%View{} = view) do
    view.id |> then(&live(Placement, &1)) |> Map.new(&{&1.task_id, &1})
  end

  ## Sections

  @doc "A view's live sections, in order."
  def list_sections(%View{} = view) do
    view.id |> live_sections() |> order_by([s], asc: s.rank, asc: s.id) |> Repo.all()
  end

  @doc "A live section the user owns."
  def get_section(%User{} = user, id) do
    case Repo.get_owned(Section, user, id) do
      %Section{discarded_at: nil} = section -> section
      _ -> nil
    end
  end

  @doc """
  A new section in a live view, last unless it is given a rank. A view
  holds at most `max_sections/0` live sections. With `unique_name: true`
  a name already used in the view is refused, as the web form does; sync
  allows it (ADR 0041).
  """
  def create_section(%User{} = user, attrs, command_id, opts \\ []) when is_map(attrs) do
    Changes.apply(user, command_id, "view_section", fn ->
      changeset = Section.create_changeset(%Section{}, user, attrs)

      with {:ok, view} <- locked_view(user, changeset),
           :ok <- room_for_one(view) do
        changeset
        |> put_new_section_rank(view.id)
        |> unique_section_name(view.id, opts)
        |> insert()
      end
    end)
  end

  @doc "Patch the name, the rank, or both. `unique_name:` is as for `create_section/4`."
  def update_section(%User{} = user, id, attrs, command_id, opts \\ []) when is_map(attrs) do
    Changes.apply(user, command_id, "view_section", fn ->
      case get_section(user, id) do
        nil ->
          {:error, :not_found}

        section ->
          section
          |> Section.update_changeset(attrs)
          |> unique_section_name(section.view_id, opts)
          |> Changes.commit()
      end
    end)
  end

  @doc """
  Moves the section right after `after_id`, another section of its view,
  or first for `nil`.
  """
  def move_section(%User{} = user, id, after_id, command_id) do
    Changes.apply(user, command_id, "view_section", fn ->
      with %Section{} = section <- get_section(user, id) || {:error, :not_found},
           {:ok, rank} <- section_rank_after(section, after_id) do
        section |> Section.update_changeset(%{rank: rank}) |> Changes.commit()
      end
    end)
  end

  @doc """
  Discards the section. The placements of its To-Do cards go to the end
  of the backlog, in their order; its other placements leave it too.
  """
  def delete_section(%User{} = user, id, command_id) do
    Changes.apply(user, command_id, "view_section", fn ->
      case get_section(user, id) do
        nil -> {:error, :not_found}
        section -> discard_section(user, command_id, section)
      end
    end)
  end

  defp discard_section(user, command_id, section) do
    placements =
      from(p in Placement,
        join: t in Task,
        on: t.id == p.task_id,
        where: p.section_id == ^section.id and is_nil(p.discarded_at),
        order_by: [asc: p.rank, asc: p.id],
        select: {p, t.state}
      )
      |> Repo.all()

    {to_do, resolved} = Enum.split_with(placements, &(elem(&1, 1) == :to_do))

    ranks =
      Stream.iterate(Rank.between(last_rank(section.view_id, nil), nil), &Rank.between(&1, nil))

    (Enum.zip(Enum.map(to_do, &elem(&1, 0)), ranks) ++
       for({placement, _state} <- resolved, do: {placement, placement.rank}))
    |> Enum.each(fn {placement, rank} ->
      Changes.cascade(user, command_id, "view_placement", placement.id, fn ->
        placement
        |> Placement.update_changeset(%{section_id: nil, rank: rank})
        |> Changes.commit()
      end)
    end)

    discard(section, &Section.discard_changeset/1)
  end

  defp live_sections(view_id) do
    where(Section, [s], s.view_id == ^view_id and is_nil(s.discarded_at))
  end

  # The view is locked, so two sections added at once cannot both take the
  # last place under the cap.
  defp locked_view(_user, %Ecto.Changeset{valid?: false} = changeset), do: {:error, changeset}

  defp locked_view(user, changeset) do
    view_id = Ecto.Changeset.get_field(changeset, :view_id)

    with %View{} = view <- get_view(user, view_id),
         %View{} = locked <- Repo.one(from v in View, where: v.id == ^view.id, lock: "FOR UPDATE") do
      {:ok, locked}
    else
      nil -> {:error, Ecto.Changeset.add_error(changeset, :view_id, "must belong to you")}
    end
  end

  defp room_for_one(view) do
    if Repo.aggregate(live_sections(view.id), :count) < @max_sections,
      do: :ok,
      else: {:error, :too_many_sections}
  end

  defp put_new_section_rank(changeset, view_id) do
    if Ecto.Changeset.get_field(changeset, :rank) do
      changeset
    else
      last = view_id |> live_sections() |> select([s], max(s.rank)) |> Repo.one()
      Ecto.Changeset.put_change(changeset, :rank, Rank.between(last, nil))
    end
  end

  defp section_rank_after(section, nil) do
    first =
      section.view_id
      |> live_sections()
      |> where([s], s.id != ^section.id)
      |> select([s], min(s.rank))
      |> Repo.one()

    {:ok, Rank.between(nil, first)}
  end

  defp section_rank_after(section, after_id) do
    siblings = section.view_id |> live_sections() |> where([s], s.id != ^section.id)

    with {:ok, after_id} <- Ecto.UUID.cast(after_id),
         %Section{rank: rank} <- Repo.one(where(siblings, [s], s.id == ^after_id)) do
      next = siblings |> where([s], s.rank > ^rank) |> select([s], min(s.rank)) |> Repo.one()
      {:ok, Rank.between(rank, next)}
    else
      _ -> {:error, :not_a_sibling}
    end
  end

  defp unique_section_name(changeset, view_id, opts) do
    name = Ecto.Changeset.get_change(changeset, :name)

    if opts[:unique_name] && is_binary(name) && section_name_used?(view_id, name, changeset) do
      Ecto.Changeset.add_error(changeset, :name, "is already used here")
    else
      changeset
    end
  end

  defp section_name_used?(view_id, name, changeset) do
    view_id
    |> live_sections()
    |> where([s], fragment("lower(?) = lower(?)", s.name, ^name))
    |> then(fn query ->
      case changeset.data.id do
        nil -> query
        id -> where(query, [s], s.id != ^id)
      end
    end)
    |> Repo.exists?()
  end

  ## Placements

  @doc """
  Files a card: writes its placement in `section_id` (nil for the backlog)
  at `rank`, creating the row the first time. The id is v5 of the pair.
  """
  def place(%User{} = user, view_id, task_id, section_id, rank, command_id) do
    id = Placement.id(view_id, task_id)

    Changes.apply(user, command_id, "view_placement", fn ->
      write_placement(user, id, %{
        "view_id" => view_id,
        "task_id" => task_id,
        "section_id" => section_id,
        "rank" => rank
      })
    end)
  end

  @doc """
  Moves a card right after the placed card of `after_task_id` in the same
  column, or first in the column for `nil`.
  """
  def move_card(%User{} = user, view_id, task_id, section_id, after_task_id, command_id) do
    with {:ok, rank} <- card_rank_after(view_id, section_id, task_id, after_task_id) do
      place(user, view_id, task_id, section_id, rank, command_id)
    end
  end

  @doc "A client's placement insert (ADR 0019): the id must be v5 of its pair."
  def insert_client_placement(%User{} = user, attrs, command_id) do
    with {:ok, view_id} <- Ecto.UUID.cast(attrs["view_id"]),
         {:ok, task_id} <- Ecto.UUID.cast(attrs["task_id"]),
         true <- Placement.id(view_id, task_id) == attrs["id"] || {:error, :invalid_id} do
      Changes.apply(user, command_id, "view_placement", fn ->
        write_placement(
          user,
          attrs["id"],
          Map.merge(attrs, %{"view_id" => view_id, "task_id" => task_id})
        )
      end)
    else
      :error -> {:error, :invalid}
      {:error, _} = error -> error
    end
  end

  @doc "A client's placement patch: section, rank, or both."
  def patch_client_placement(%User{} = user, id, fields, command_id) do
    Changes.apply(user, command_id, "view_placement", fn ->
      case Repo.get_owned(Placement, user, id) do
        %Placement{discarded_at: nil} = placement ->
          write_placement(
            user,
            placement.id,
            Map.merge(fields, %{
              "view_id" => placement.view_id,
              "task_id" => placement.task_id
            })
          )

        _ ->
          {:error, :not_found}
      end
    end)
  end

  defp write_placement(user, id, attrs) do
    with %View{} = view <- get_view(user, attrs["view_id"]) || {:error, :not_found},
         %Task{} <- Tasks.get_task(user, attrs["task_id"]) || {:error, :not_found},
         :ok <- live_section(view, Map.get(attrs, "section_id")) do
      case Repo.get(Placement, id) do
        nil ->
          user |> Placement.create_changeset(attrs) |> insert()

        %Placement{user_id: user_id} = placement when user_id == user.id ->
          placement
          |> Placement.update_changeset(Map.take(attrs, ~w(section_id rank)))
          |> Changes.commit()

        _other ->
          {:error, :not_found}
      end
    end
  end

  # A placement may be filed only in a live section of its own view.
  defp live_section(_view, nil), do: :ok

  defp live_section(view, section_id) do
    with {:ok, id} <- Ecto.UUID.cast(section_id),
         true <- Repo.exists?(where(live_sections(view.id), [s], s.id == ^id)) do
      :ok
    else
      _ -> {:error, :invalid}
    end
  end

  # The highest rank among a column's live placements: a section, or the
  # backlog for nil.
  defp last_rank(view_id, section_id) do
    view_id |> column(section_id) |> select([p], max(p.rank)) |> Repo.one()
  end

  defp column(view_id, section_id) do
    query = where(Placement, [p], p.view_id == ^view_id and is_nil(p.discarded_at))

    if section_id,
      do: where(query, [p], p.section_id == ^section_id),
      else: where(query, [p], is_nil(p.section_id))
  end

  defp card_rank_after(view_id, section_id, task_id, nil) do
    first =
      view_id
      |> column(section_id)
      |> where([p], p.task_id != ^task_id)
      |> select([p], min(p.rank))
      |> Repo.one()

    {:ok, Rank.between(nil, first)}
  end

  defp card_rank_after(view_id, section_id, task_id, after_task_id) do
    siblings = view_id |> column(section_id) |> where([p], p.task_id != ^task_id)

    case Repo.one(where(siblings, [p], p.task_id == ^after_task_id)) do
      %Placement{rank: rank} ->
        next = siblings |> where([p], p.rank > ^rank) |> select([p], min(p.rank)) |> Repo.one()
        {:ok, Rank.between(rank, next)}

      nil ->
        {:error, :not_a_sibling}
    end
  end

  @doc """
  Copies each live placement of `source` to `copy`, a new occurrence
  (ADR 0044): same view and section, right after the source in its
  column. A placement whose view or section is gone is not copied, and
  the copy goes to the backlog when only its section is gone. The copies'
  command ids derive from `command_id`, so a replay names the same rows.
  """
  def copy_placements(%User{} = user, %Task{} = source, %Task{} = copy, command_id) do
    placements =
      from(p in Placement,
        join: v in View,
        on: v.id == p.view_id,
        where: p.task_id == ^source.id and is_nil(p.discarded_at) and is_nil(v.discarded_at),
        order_by: [asc: p.id]
      )
      |> Repo.all()

    for placement <- placements do
      section_id = live_section_id(placement)
      id = Placement.id(placement.view_id, copy.id)

      rank =
        if section_id == placement.section_id do
          {:ok, rank} =
            card_rank_after(placement.view_id, section_id, copy.id, source.id)

          rank
        else
          Rank.between(last_rank(placement.view_id, nil), nil)
        end

      Changes.cascade(user, command_id, "view_placement", id, fn ->
        write_placement(user, id, %{
          "view_id" => placement.view_id,
          "task_id" => copy.id,
          "section_id" => section_id,
          "rank" => rank
        })
      end)
    end

    :ok
  end

  defp live_section_id(%Placement{section_id: nil}), do: nil

  defp live_section_id(%Placement{section_id: id, view_id: view_id}) do
    if Repo.exists?(where(live_sections(view_id), [s], s.id == ^id)), do: id
  end
end
