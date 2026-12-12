defmodule MarskalWeb.ClientTextTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias MarskalWeb.ClientText

  test "reads the Svelte pages' t() and nt() calls" do
    %{singular: singular, plural: plural} = ClientText.messages()

    assert "Add a task" in singular
    assert "Due %{when}" in singular
    assert {"1 task", "%{count} tasks"} in plural
  end

  test "the catalogue keeps placeholders for the client to fill" do
    catalogue = ClientText.catalogue()

    assert catalogue.messages["Due %{when}"] == "Due %{when}"
    # The count in a form comes back as the placeholder, which fills the same.
    assert catalogue.plurals["1 task"] == ["%{count} task", "%{count} tasks"]
    assert Enum.at(catalogue.pluralIndex, 1) == 0
    assert Enum.at(catalogue.pluralIndex, 2) == 1
    assert Enum.count(catalogue.pluralIndex) == 200
  end

  test "a singular message may name a count, filled by the client too" do
    {catalogue, log} = with_log(&ClientText.catalogue/0)

    message = "Missed %{count} times, %{first} to %{last}"
    assert catalogue.messages[message] == message
    refute log =~ "missing Gettext bindings"
  end

  test "extraction puts the pages' messages in default.pot" do
    pot = File.read!(Application.app_dir(:marskal, "priv/gettext/default.pot"))

    assert pot =~ ~s(msgid "Due %{when}")
    assert pot =~ ~s(msgid_plural "%{count} tasks")
  end
end
