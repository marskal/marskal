defmodule Marskal.Perspectives do
  @moduledoc """
  Perspectives, their sections, and placements (ADR 0044).

  A perspective is a stored rule plus a layout. The rule decides which tasks it
  shows (`Marskal.Perspectives.Rule`); on a board, the perspective's sections and the
  placements of moved cards decide where each card sits. A tag board is a
  perspective a tag points at through `tags.perspective_id`; the perspectives themselves name
  tags only inside their rule.
  """

  import Ecto.Query
  alias Marskal.Accounts.User
  alias Marskal.Changes
  alias Marskal.Perspectives.Perspective
  alias Marskal.Perspectives.Placement
  alias Marskal.Perspectives.Rule
  alias Marskal.Perspectives.Section
  alias Marskal.Rank
  alias Marskal.Repo
  alias Marskal.Tags
  alias Marskal.Tags.Tag
  alias Marskal.Tasks
  alias Marskal.Tasks.Task

  @max_sections 50

  @doc "The most live sections one perspective may have."
  def max_sections, do: @max_sections

  ## Perspectives

  @doc "A live perspective the user owns."
  def get_perspective(%User{} = user, id) do
    case Repo.get_owned(Perspective, user, id) do
      %Perspective{discarded_at: nil} = perspective -> perspective
      _ -> nil
    end
  end

  @doc "The tag's own perspective, while both are live."
  def tag_perspective(_user, %Tag{perspective_id: nil}), do: nil
  def tag_perspective(%User{} = user, %Tag{perspective_id: id}), do: get_perspective(user, id)

  @doc """
  A new perspective, last among the user's unless it is given a rank. The rule
  must parse, and every id it names must be one of the user's live tags,
  or one merged into a live tag.
  """
  def create_perspective(%User{} = user, attrs, command_id) when is_map(attrs) do
    Changes.apply(user, command_id, "perspective", fn -> insert_perspective(user, attrs) end)
  end

  defp insert_perspective(user, attrs) do
    changeset =
      %Perspective{}
      |> Perspective.create_changeset(user, attrs)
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
  Patch any of name, rule, layout, and rank. A tag's own perspective keeps its
  rule.
  """
  def update_perspective(%User{} = user, id, attrs, command_id) when is_map(attrs) do
    Changes.apply(user, command_id, "perspective", fn ->
      case get_perspective(user, id) do
        nil ->
          {:error, :not_found}

        perspective ->
          perspective
          |> Perspective.update_changeset(attrs)
          |> validate_rule(user)
          |> keep_tag_rule(user, perspective)
          |> Changes.commit()
      end
    end)
  end

  @doc """
  Discards the perspective, its sections, and its placements, and unlinks a tag
  that points at it. Each row gets its own change under a command id
  derived from this one.
  """
  def delete_perspective(%User{} = user, id, command_id) do
    Changes.apply(user, command_id, "perspective", fn ->
      case get_perspective(user, id) do
        nil -> {:error, :not_found}
        perspective -> discard_perspective(user, command_id, perspective)
      end
    end)
  end

  @doc false
  # For `Marskal.Tags`, inside a command of its own.
  def discard_perspective(user, command_id, %Perspective{} = perspective) do
    for tag <- Repo.all(from t in Tag, where: t.perspective_id == ^perspective.id) do
      Changes.cascade(user, command_id, "tag", tag.id, fn ->
        changeset = Ecto.Changeset.change(tag, perspective_id: nil)
        {:ok, Repo.update!(changeset), changeset}
      end)
    end

    for placement <- live(Placement, perspective.id) do
      Changes.cascade(user, command_id, "perspective_placement", placement.id, fn ->
        discard(placement, &Placement.discard_changeset/1)
      end)
    end

    for section <- live(Section, perspective.id) do
      Changes.cascade(user, command_id, "perspective_section", section.id, fn ->
        discard(section, &Section.discard_changeset/1)
      end)
    end

    discard(perspective, &Perspective.discard_changeset/1)
  end

  defp live(schema, perspective_id) do
    schema
    |> where([r], r.perspective_id == ^perspective_id and is_nil(r.discarded_at))
    |> order_by([r], asc: r.id)
    |> Repo.all()
  end

  defp discard(record, changeset_fun) do
    changeset = changeset_fun.(record)
    {:ok, Repo.update!(changeset), changeset}
  end

  @doc """
  Draws a tag as a list or a board. The first time, this creates the
  tag's own perspective, with the rule `{"tag": id}`, and points the tag at it,
  in one command. After that it patches the perspective's layout.
  """
  def set_tag_layout(%User{} = user, tag_id, layout, command_id) do
    case Tags.get_tag(user, tag_id) do
      nil -> {:error, :not_found}
      tag -> set_layout(user, tag, tag_perspective(user, tag), layout, command_id)
    end
  end

  defp set_layout(user, _tag, %Perspective{} = perspective, layout, command_id),
    do: update_perspective(user, perspective.id, %{layout: layout}, command_id)

  defp set_layout(user, tag, nil, layout, command_id) do
    Changes.apply(user, command_id, "perspective", fn ->
      create_tag_perspective(user, tag, layout, command_id)
    end)
  end

  defp create_tag_perspective(user, tag, layout, command_id) do
    with {:ok, perspective, changeset} <-
           insert_perspective(user, %{rule: %{"tag" => tag.id}, layout: layout}) do
      Changes.cascade(user, command_id, "tag", tag.id, fn ->
        tag |> Ecto.Changeset.change(perspective_id: perspective.id) |> Changes.commit()
      end)

      {:ok, perspective, changeset}
    end
  end

  @doc """
  The perspective a tag's perspective is moved to when `duplicate` is merged into
  `target` (ADR 0044): the target takes the duplicate's perspective when it has
  none; when both have one, the duplicate's is discarded. Called from
  `Marskal.Tags` inside the merge's command.
  """
  def merge_tag_perspective(user, command_id, %Tag{} = duplicate, %Tag{} = target) do
    case {tag_perspective(user, duplicate), tag_perspective(user, target)} do
      {nil, _} ->
        :ok

      {perspective, nil} ->
        Changes.cascade(user, command_id, "tag", duplicate.id, fn ->
          duplicate |> Ecto.Changeset.change(perspective_id: nil) |> Changes.commit()
        end)

        Changes.cascade(user, command_id, "tag", target.id, fn ->
          target |> Ecto.Changeset.change(perspective_id: perspective.id) |> Changes.commit()
        end)

        :ok

      {perspective, _kept} ->
        Changes.cascade(user, command_id, "perspective", perspective.id, fn ->
          discard_perspective(user, command_id, perspective)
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

  defp keep_tag_rule(changeset, user, perspective) do
    if Ecto.Changeset.changed?(changeset, :rule) and
         Repo.exists?(
           from t in Tag, where: t.perspective_id == ^perspective.id and t.user_id == ^user.id
         ),
       do: Ecto.Changeset.add_error(changeset, :rule, "cannot change on a tag's board"),
       else: changeset
  end

  defp put_new_rank(%Ecto.Changeset{valid?: false} = changeset, _user), do: changeset

  defp put_new_rank(changeset, user) do
    if Ecto.Changeset.get_field(changeset, :rank) do
      changeset
    else
      last =
        Perspective
        |> where([v], v.user_id == ^user.id and is_nil(v.discarded_at))
        |> select([v], max(v.rank))
        |> Repo.one()

      Ecto.Changeset.put_change(changeset, :rank, Rank.between(last, nil))
    end
  end

  ## Reading

  @doc """
  The user's tasks the perspective's rule matches, live and of any state, oldest
  first. The rule is resolved through merged tags first. Visibility
  (state, deferred, unavailable) is the caller's.
  """
  def matching_query(%User{} = user, %Perspective{rule: rule}, tree \\ nil) do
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

  @doc "The perspective's live placements, keyed by task id."
  def placements(%Perspective{} = perspective) do
    perspective.id |> then(&live(Placement, &1)) |> Map.new(&{&1.task_id, &1})
  end

  ## Sections

  @doc "A perspective's live sections, in order."
  def list_sections(%Perspective{} = perspective) do
    perspective.id |> live_sections() |> order_by([s], asc: s.rank, asc: s.id) |> Repo.all()
  end

  @doc "A live section the user owns."
  def get_section(%User{} = user, id) do
    case Repo.get_owned(Section, user, id) do
      %Section{discarded_at: nil} = section -> section
      _ -> nil
    end
  end

  @doc """
  A new section in a live perspective, last unless it is given a rank. A perspective
  holds at most `max_sections/0` live sections. With `unique_name: true`
  a name already used in the perspective is refused, as the web form does; sync
  allows it (ADR 0041).
  """
  def create_section(%User{} = user, attrs, command_id, opts \\ []) when is_map(attrs) do
    Changes.apply(user, command_id, "perspective_section", fn ->
      changeset = Section.create_changeset(%Section{}, user, attrs)

      with {:ok, perspective} <- locked_perspective(user, changeset),
           :ok <- room_for_one(perspective) do
        changeset
        |> put_new_section_rank(perspective.id)
        |> unique_section_name(perspective.id, opts)
        |> insert()
      end
    end)
  end

  @doc "Patch the name, the rank, or both. `unique_name:` is as for `create_section/4`."
  def update_section(%User{} = user, id, attrs, command_id, opts \\ []) when is_map(attrs) do
    Changes.apply(user, command_id, "perspective_section", fn ->
      case get_section(user, id) do
        nil ->
          {:error, :not_found}

        section ->
          section
          |> Section.update_changeset(attrs)
          |> unique_section_name(section.perspective_id, opts)
          |> Changes.commit()
      end
    end)
  end

  @doc """
  Moves the section right after `after_id`, another section of its perspective,
  or first for `nil`.
  """
  def move_section(%User{} = user, id, after_id, command_id) do
    Changes.apply(user, command_id, "perspective_section", fn ->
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
    Changes.apply(user, command_id, "perspective_section", fn ->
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
      Stream.iterate(
        Rank.between(last_rank(section.perspective_id, nil), nil),
        &Rank.between(&1, nil)
      )

    (Enum.zip(Enum.map(to_do, &elem(&1, 0)), ranks) ++
       for({placement, _state} <- resolved, do: {placement, placement.rank}))
    |> Enum.each(fn {placement, rank} ->
      Changes.cascade(user, command_id, "perspective_placement", placement.id, fn ->
        placement
        |> Placement.update_changeset(%{section_id: nil, rank: rank})
        |> Changes.commit()
      end)
    end)

    discard(section, &Section.discard_changeset/1)
  end

  defp live_sections(perspective_id) do
    where(Section, [s], s.perspective_id == ^perspective_id and is_nil(s.discarded_at))
  end

  # The perspective is locked, so two sections added at once cannot both take the
  # last place under the cap.
  defp locked_perspective(_user, %Ecto.Changeset{valid?: false} = changeset),
    do: {:error, changeset}

  defp locked_perspective(user, changeset) do
    perspective_id = Ecto.Changeset.get_field(changeset, :perspective_id)

    with %Perspective{} = perspective <- get_perspective(user, perspective_id),
         %Perspective{} = locked <-
           Repo.one(from v in Perspective, where: v.id == ^perspective.id, lock: "FOR UPDATE") do
      {:ok, locked}
    else
      nil -> {:error, Ecto.Changeset.add_error(changeset, :perspective_id, "must belong to you")}
    end
  end

  defp room_for_one(perspective) do
    if Repo.aggregate(live_sections(perspective.id), :count) < @max_sections,
      do: :ok,
      else: {:error, :too_many_sections}
  end

  defp put_new_section_rank(changeset, perspective_id) do
    if Ecto.Changeset.get_field(changeset, :rank) do
      changeset
    else
      last = perspective_id |> live_sections() |> select([s], max(s.rank)) |> Repo.one()
      Ecto.Changeset.put_change(changeset, :rank, Rank.between(last, nil))
    end
  end

  defp section_rank_after(section, nil) do
    first =
      section.perspective_id
      |> live_sections()
      |> where([s], s.id != ^section.id)
      |> select([s], min(s.rank))
      |> Repo.one()

    {:ok, Rank.between(nil, first)}
  end

  defp section_rank_after(section, after_id) do
    siblings = section.perspective_id |> live_sections() |> where([s], s.id != ^section.id)

    with {:ok, after_id} <- Ecto.UUID.cast(after_id),
         %Section{rank: rank} <- Repo.one(where(siblings, [s], s.id == ^after_id)) do
      next = siblings |> where([s], s.rank > ^rank) |> select([s], min(s.rank)) |> Repo.one()
      {:ok, Rank.between(rank, next)}
    else
      _ -> {:error, :not_a_sibling}
    end
  end

  defp unique_section_name(changeset, perspective_id, opts) do
    name = Ecto.Changeset.get_change(changeset, :name)

    if opts[:unique_name] && is_binary(name) &&
         section_name_used?(perspective_id, name, changeset) do
      Ecto.Changeset.add_error(changeset, :name, "is already used here")
    else
      changeset
    end
  end

  defp section_name_used?(perspective_id, name, changeset) do
    perspective_id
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
  def place(%User{} = user, perspective_id, task_id, section_id, rank, command_id) do
    id = Placement.id(perspective_id, task_id)

    Changes.apply(user, command_id, "perspective_placement", fn ->
      write_placement(user, id, %{
        "perspective_id" => perspective_id,
        "task_id" => task_id,
        "section_id" => section_id,
        "rank" => rank
      })
    end)
  end

  @doc """
  Moves a card in `section_id` (nil: the backlog) to `at`: `{:after,
  task_id}`, `{:before, task_id}`, `:first`, or `:last`. A task id alone is
  `{:after, id}`, and nil is `:first`.

  In the backlog, the cards with no placement come after the placed ones,
  oldest first, so they have no rank to go between (ADR 0044). A card put
  among them, or last, first files the To-Do ones ahead of where it goes,
  in that order, in the same command: it lands where it was put, and the
  cards before it stay where they were.
  """
  def move_card(%User{} = user, perspective_id, task_id, section_id, at, command_id) do
    id = Placement.id(perspective_id, task_id)

    Changes.apply(user, command_id, "perspective_placement", fn ->
      with %Perspective{} = perspective <-
             get_perspective(user, perspective_id) || {:error, :not_found},
           :ok <- live_section(perspective, section_id),
           {:ok, rank} <-
             card_rank(user, perspective, section_id, task_id, position(at), command_id) do
        write_placement(user, id, %{
          "perspective_id" => perspective.id,
          "task_id" => task_id,
          "section_id" => section_id,
          "rank" => rank
        })
      end
    end)
  end

  defp position(nil), do: :first
  defp position(id) when is_binary(id), do: {:after, id}
  defp position(at), do: at

  defp card_rank(_user, perspective, section_id, task_id, :first, _command_id),
    do: card_rank_after(perspective.id, section_id, task_id, nil)

  defp card_rank(user, perspective, nil, task_id, :last, command_id),
    do: file_unplaced(user, perspective, task_id, :all, command_id)

  defp card_rank(_user, perspective, section_id, task_id, :last, _command_id) do
    last = perspective.id |> column(section_id) |> where([p], p.task_id != ^task_id)
    {:ok, Rank.between(Repo.one(select(last, [p], max(p.rank))), nil)}
  end

  defp card_rank(user, perspective, section_id, task_id, {:after, anchor}, command_id) do
    case card_rank_after(perspective.id, section_id, task_id, anchor) do
      {:error, :not_a_sibling} when is_nil(section_id) ->
        file_unplaced(user, perspective, task_id, {:through, anchor}, command_id)

      rank ->
        rank
    end
  end

  defp card_rank(user, perspective, section_id, task_id, {:before, anchor}, command_id) do
    siblings = perspective.id |> column(section_id) |> where([p], p.task_id != ^task_id)

    case Repo.one(where(siblings, [p], p.task_id == ^anchor)) do
      %Placement{rank: rank} ->
        previous = siblings |> where([p], p.rank < ^rank) |> select([p], max(p.rank))
        {:ok, Rank.between(Repo.one(previous), rank)}

      nil when is_nil(section_id) ->
        file_unplaced(user, perspective, task_id, {:until, anchor}, command_id)

      nil ->
        {:error, :not_a_sibling}
    end
  end

  # Files the backlog's unplaced To-Do cards, oldest first, up to `bound`
  # (`:all`, `{:through, id}`, or `{:until, id}`), after its placed ones,
  # leaving out the card being moved. Answers the rank right after them.
  defp file_unplaced(user, perspective, task_id, bound, command_id) do
    with {:ok, ahead} <- ahead(unplaced(user, perspective, task_id), bound) do
      start = last_rank(perspective.id, nil)

      last =
        Enum.reduce(ahead, start, fn task, previous ->
          rank = Rank.between(previous, nil)
          file_in_backlog(user, perspective, task, rank, command_id)
          rank
        end)

      {:ok, Rank.between(last, nil)}
    end
  end

  defp file_in_backlog(user, perspective, task, rank, command_id) do
    id = Placement.id(perspective.id, task.id)

    Changes.cascade(user, command_id, "perspective_placement", id, fn ->
      write_placement(user, id, %{
        "perspective_id" => perspective.id,
        "task_id" => task.id,
        "section_id" => nil,
        "rank" => rank
      })
    end)
  end

  defp ahead(tasks, :all), do: {:ok, tasks}

  defp ahead(tasks, {bound, id}) do
    case Enum.find_index(tasks, &(&1.id == id)) do
      nil -> {:error, :not_a_sibling}
      index when bound == :through -> {:ok, Enum.take(tasks, index + 1)}
      index -> {:ok, Enum.take(tasks, index)}
    end
  end

  # The To-Do tasks the rule matches with no placement, oldest first.
  defp unplaced(user, perspective, task_id) do
    placed =
      from p in Placement,
        where: p.perspective_id == ^perspective.id and is_nil(p.discarded_at),
        select: p.task_id

    user
    |> matching_query(perspective)
    |> where([t], t.state == :to_do and t.id != ^task_id and t.id not in subquery(placed))
    |> Repo.all()
  end

  ## The board

  @doc """
  A board's cards and what they hold (ADR 0044). `show:` is as in
  `Marskal.Tasks.list_open/2`, and applies to the cards and to what is
  below them. A task the rule matches is a card unless it is below
  another one, which then holds it with its other subtasks.

  Returns `%{cards: [task], below: [task], placements: %{task_id =>
  placement}}`. `cards` are in board order: the placed ones by rank, then
  the rest oldest first. `below` is every task inside a card.
  """
  def board(%User{} = user, %Perspective{} = perspective, show) do
    shown = fn query ->
      query
      |> Tasks.where_shown(user, show)
      |> Repo.all()
      |> then(&Tasks.without_deferred(user, &1, show))
    end

    matching = user |> matching_query(perspective) |> then(shown)
    below = below(user, Enum.map(matching, & &1.id), shown)
    inside = MapSet.new(below, & &1.id)
    placements = placements(perspective)

    cards =
      matching
      |> Enum.reject(&MapSet.member?(inside, &1.id))
      |> Enum.sort_by(&board_order(&1, placements))

    %{cards: cards, below: below, placements: placements}
  end

  defp board_order(task, placements) do
    case placements[task.id] do
      %Placement{rank: rank} -> {0, rank, task.id}
      nil -> {1, DateTime.to_unix(task.inserted_at, :microsecond), task.id}
    end
  end

  defp below(_user, [], _shown), do: []

  defp below(user, ids, shown) do
    children =
      from t in Task,
        where: t.user_id == ^user.id and t.parent_id in ^ids,
        select: %{id: t.id}

    deeper =
      from t in Task,
        join: b in "board_below",
        on: t.parent_id == b.id,
        select: %{id: t.id}

    below_ids =
      from(b in "board_below", select: type(b.id, Ecto.UUID))
      |> recursive_ctes(true)
      |> with_cte("board_below", as: ^union(children, ^deeper))

    shown.(where(Task, [t], t.id in subquery(below_ids)))
  end

  @doc "A client's placement insert (ADR 0019): the id must be v5 of its pair."
  def insert_client_placement(%User{} = user, attrs, command_id) do
    with {:ok, perspective_id} <- Ecto.UUID.cast(attrs["perspective_id"]),
         {:ok, task_id} <- Ecto.UUID.cast(attrs["task_id"]),
         true <- Placement.id(perspective_id, task_id) == attrs["id"] || {:error, :invalid_id} do
      Changes.apply(user, command_id, "perspective_placement", fn ->
        write_placement(
          user,
          attrs["id"],
          Map.merge(attrs, %{"perspective_id" => perspective_id, "task_id" => task_id})
        )
      end)
    else
      :error -> {:error, :invalid}
      {:error, _} = error -> error
    end
  end

  @doc "A client's placement patch: section, rank, or both."
  def patch_client_placement(%User{} = user, id, fields, command_id) do
    Changes.apply(user, command_id, "perspective_placement", fn ->
      case Repo.get_owned(Placement, user, id) do
        %Placement{discarded_at: nil} = placement ->
          write_placement(
            user,
            placement.id,
            Map.merge(fields, %{
              "perspective_id" => placement.perspective_id,
              "task_id" => placement.task_id
            })
          )

        _ ->
          {:error, :not_found}
      end
    end)
  end

  defp write_placement(user, id, attrs) do
    with %Perspective{} = perspective <-
           get_perspective(user, attrs["perspective_id"]) || {:error, :not_found},
         %Task{} <- Tasks.get_task(user, attrs["task_id"]) || {:error, :not_found},
         :ok <- live_section(perspective, Map.get(attrs, "section_id")) do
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

  # A placement may be filed only in a live section of its own perspective.
  defp live_section(_perspective, nil), do: :ok

  defp live_section(perspective, section_id) do
    with {:ok, id} <- Ecto.UUID.cast(section_id),
         true <- Repo.exists?(where(live_sections(perspective.id), [s], s.id == ^id)) do
      :ok
    else
      _ -> {:error, :invalid}
    end
  end

  # The highest rank among a column's live placements: a section, or the
  # backlog for nil.
  defp last_rank(perspective_id, section_id) do
    perspective_id |> column(section_id) |> select([p], max(p.rank)) |> Repo.one()
  end

  defp column(perspective_id, section_id) do
    query = where(Placement, [p], p.perspective_id == ^perspective_id and is_nil(p.discarded_at))

    if section_id,
      do: where(query, [p], p.section_id == ^section_id),
      else: where(query, [p], is_nil(p.section_id))
  end

  defp card_rank_after(perspective_id, section_id, task_id, nil) do
    first =
      perspective_id
      |> column(section_id)
      |> where([p], p.task_id != ^task_id)
      |> select([p], min(p.rank))
      |> Repo.one()

    {:ok, Rank.between(nil, first)}
  end

  defp card_rank_after(perspective_id, section_id, task_id, after_task_id) do
    siblings = perspective_id |> column(section_id) |> where([p], p.task_id != ^task_id)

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
  (ADR 0044): same perspective and section, right after the source in its
  column. A placement whose perspective or section is gone is not copied, and
  the copy goes to the backlog when only its section is gone. The copies'
  command ids derive from `command_id`, so a replay names the same rows.
  """
  def copy_placements(%User{} = user, %Task{} = source, %Task{} = copy, command_id) do
    placements =
      from(p in Placement,
        join: v in Perspective,
        on: v.id == p.perspective_id,
        where: p.task_id == ^source.id and is_nil(p.discarded_at) and is_nil(v.discarded_at),
        order_by: [asc: p.id]
      )
      |> Repo.all()

    for placement <- placements do
      section_id = live_section_id(placement)
      id = Placement.id(placement.perspective_id, copy.id)

      rank =
        if section_id == placement.section_id do
          {:ok, rank} =
            card_rank_after(placement.perspective_id, section_id, copy.id, source.id)

          rank
        else
          Rank.between(last_rank(placement.perspective_id, nil), nil)
        end

      Changes.cascade(user, command_id, "perspective_placement", id, fn ->
        write_placement(user, id, %{
          "perspective_id" => placement.perspective_id,
          "task_id" => copy.id,
          "section_id" => section_id,
          "rank" => rank
        })
      end)
    end

    :ok
  end

  defp live_section_id(%Placement{section_id: nil}), do: nil

  defp live_section_id(%Placement{section_id: id, perspective_id: perspective_id}) do
    if Repo.exists?(where(live_sections(perspective_id), [s], s.id == ^id)), do: id
  end
end
