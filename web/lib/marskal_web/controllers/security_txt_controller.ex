defmodule MarskalWeb.SecurityTxtController do
  @moduledoc """
  `GET /.well-known/security.txt`.

  The body comes from `MarskalWeb.SecurityTxt`. When the operator has not
  configured it, or a value is not valid, the response is 404.
  """

  use MarskalWeb, :controller

  require Logger

  def show(conn, _params) do
    case MarskalWeb.SecurityTxt.render() do
      {:ok, body} ->
        conn
        |> put_resp_content_type("text/plain", "utf-8")
        |> send_resp(200, body)

      :unconfigured ->
        not_found(conn)

      {:error, reason} ->
        Logger.warning("security.txt is not served: #{reason}")
        not_found(conn)
    end
  end

  defp not_found(conn) do
    conn
    |> put_resp_content_type("text/plain", "utf-8")
    |> send_resp(404, "")
  end
end
