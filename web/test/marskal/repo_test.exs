defmodule Marskal.RepoTest do
  use Marskal.DataCase, async: true

  test "sessions run in UTC whatever the cluster's zone" do
    assert %{rows: [["UTC"]]} = Repo.query!("SHOW timezone")
  end
end
