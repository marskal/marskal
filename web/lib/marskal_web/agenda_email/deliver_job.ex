defmodule MarskalWeb.AgendaEmail.DeliverJob do
  @moduledoc "Sends one user the agenda for one day (`MarskalWeb.AgendaEmail.deliver/2`)."

  use Oban.Worker,
    queue: :default,
    max_attempts: 5,
    unique: [period: :infinity, keys: [:user_id, :on], states: :all]

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"user_id" => user_id, "on" => on}}) do
    with %Marskal.Accounts.User{} = user <- Marskal.Repo.get(Marskal.Accounts.User, user_id),
         {:ok, _email} <- MarskalWeb.AgendaEmail.deliver(user, Date.from_iso8601!(on)) do
      :ok
    else
      nil -> {:cancel, :no_user}
      reason when reason in [:empty, :off] -> :ok
      {:error, reason} -> {:error, reason}
    end
  end
end
