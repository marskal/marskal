defmodule Marskal.Perspectives.Rule do
  @moduledoc """
  A perspective's rule (ADR 0044): a small JSON expression over a task's read
  values. It decides which tasks a perspective shows, never where they sit.

  v1 has one operator:

      %{"tag" => tag_id}

  It matches a task whose effective tags (ADR 0005) include that tag or
  one of its descendants. More operators come one at a time, each with
  vectors in `core/fixtures/perspective_rules.json`, which `core/rules` runs too.

  Everything here is a pure function of the rule, except `where/3`, which
  builds a query, and `resolve/2`, which takes a lookup.
  """

  import Ecto.Query
  alias Marskal.Tags.ProjectTag
  alias Marskal.Tags.TaskTag
  alias Marskal.Tags.Tree

  @max_depth 8
  @max_bytes 4096

  @type t :: map()

  @doc """
  Checks a rule's shape. Returns the rule with its ids lowercased, or an
  error: `:unknown_operator` for an operator this version does not know,
  `:invalid_rule` for anything else malformed, `:rule_too_large` past the
  size and depth caps.
  """
  def parse(rule) do
    with :ok <- check_size(rule) do
      parse(rule, 1)
    end
  end

  defp check_size(rule) do
    case Jason.encode(rule) do
      {:ok, json} when byte_size(json) <= @max_bytes -> :ok
      {:ok, _json} -> {:error, :rule_too_large}
      {:error, _} -> {:error, :invalid_rule}
    end
  end

  defp parse(_rule, depth) when depth > @max_depth, do: {:error, :rule_too_large}

  defp parse(%{} = rule, _depth) when map_size(rule) == 1 do
    [{operator, argument}] = Map.to_list(rule)
    operator(operator, argument)
  end

  defp parse(_rule, _depth), do: {:error, :invalid_rule}

  defp operator("tag", id) when is_binary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> {:ok, %{"tag" => id}}
      :error -> {:error, :invalid_rule}
    end
  end

  defp operator("tag", _id), do: {:error, :invalid_rule}
  defp operator(_operator, _argument), do: {:error, :unknown_operator}

  @doc "The ids a rule names, by kind: `%{tag: [id]}`."
  def ids(%{"tag" => id}), do: %{tag: [id]}

  @doc """
  The rule with each tag id replaced by `resolve_tag.(id)`: the live tag a
  merged one went into, or nil for one that is gone. A rule naming nil
  matches nothing.
  """
  def resolve(%{"tag" => id}, resolve_tag), do: %{"tag" => resolve_tag.(id)}

  @doc """
  Whether a task matches, from its read values: `tag_ids`, its effective
  tag ids. `tree` is the user's live tags; the rule must be resolved.
  """
  def matches?(%{"tag" => nil}, _task, _tree), do: false

  def matches?(%{"tag" => id}, %{tag_ids: tag_ids}, %Tree{} = tree) do
    subtree = tree |> Tree.subtree_ids(id) |> MapSet.new()
    Enum.any?(tag_ids, &MapSet.member?(subtree, &1))
  end

  @doc """
  The rule as a condition on `Marskal.Tasks.Task` (binding `t`), for the
  user's tasks. The rule must be resolved.
  """
  def where(%{"tag" => nil}, _user, _tree), do: dynamic(false)

  def where(%{"tag" => id}, user, %Tree{} = tree) do
    ids = Tree.subtree_ids(tree, id)

    tagged =
      from l in TaskTag,
        where: l.user_id == ^user.id and l.tag_id in ^ids and is_nil(l.discarded_at),
        select: l.task_id

    via_project =
      from l in ProjectTag,
        where: l.user_id == ^user.id and l.tag_id in ^ids and is_nil(l.discarded_at),
        select: l.project_id

    dynamic([t], t.id in subquery(tagged) or t.project_id in subquery(via_project))
  end
end
