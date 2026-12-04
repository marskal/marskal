defmodule MarskalWeb.Shell.InspectorProps do
  @moduledoc """
  The inspector's props: the selected record as the inspector shows it.
  """

  @doc "The change events that may change the inspector."
  def events, do: MarskalWeb.Shell.all_events()

  def build(_user, nil), do: nil
  def build(_user, %{type: type, id: id}), do: %{type: type, id: id}
end
