defmodule MarskalWeb.Shell.RepeatProps do
  @moduledoc """
  The repeat panel's props, for a task or project in the inspector
  (`MarskalWeb.Shell.InspectorProps` includes them under `repeat`).
  """

  @doc "The repeat panel for `record` (a task or project), or nil."
  def build(_user, _kind, _record), do: nil
end
