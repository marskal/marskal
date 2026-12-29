defmodule MarskalWeb.SecurityTxtControllerTest do
  use MarskalWeb.ConnCase, async: false

  import ExUnit.CaptureLog

  setup do
    previous = Application.get_env(:marskal, MarskalWeb.SecurityTxt)
    Application.delete_env(:marskal, MarskalWeb.SecurityTxt)

    on_exit(fn ->
      if previous do
        Application.put_env(:marskal, MarskalWeb.SecurityTxt, previous)
      else
        Application.delete_env(:marskal, MarskalWeb.SecurityTxt)
      end
    end)

    :ok
  end

  test "GET /.well-known/security.txt is absent until it is configured", %{conn: conn} do
    {conn, log} = with_log(fn -> get(conn, ~p"/.well-known/security.txt") end)

    assert response(conn, 404) == ""
    assert get_resp_header(conn, "content-type") == ["text/plain; charset=utf-8"]
    assert get_resp_header(conn, "set-cookie") == []
    refute log =~ "security.txt is not served"
  end

  test "GET /.well-known/security.txt is the configured file", %{conn: conn} do
    Application.put_env(:marskal, MarskalWeb.SecurityTxt,
      contact: "mailto:security@example.com",
      expires: "2999-01-01T00:00:00Z"
    )

    conn = get(conn, ~p"/.well-known/security.txt")

    assert response(conn, 200) == """
           Contact: mailto:security@example.com
           Expires: 2999-01-01T00:00:00Z
           """

    assert get_resp_header(conn, "content-type") == ["text/plain; charset=utf-8"]
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    assert get_resp_header(conn, "set-cookie") == []
  end

  test "HEAD /.well-known/security.txt has no body", %{conn: conn} do
    Application.put_env(:marskal, MarskalWeb.SecurityTxt,
      contact: "mailto:security@example.com",
      expires: "2999-01-01T00:00:00Z"
    )

    conn = head(conn, ~p"/.well-known/security.txt")

    assert response(conn, 200) == ""
    assert get_resp_header(conn, "set-cookie") == []
  end

  test "an invalid setting is a 404 and a warning", %{conn: conn} do
    Application.put_env(:marskal, MarskalWeb.SecurityTxt,
      contact: "security@example.com",
      expires: "2999-01-01T00:00:00Z"
    )

    log =
      capture_log(fn ->
        assert response(get(conn, ~p"/.well-known/security.txt"), 404) == ""
      end)

    assert log =~ "security.txt is not served"
    assert log =~ "SECURITY_TXT_CONTACT"
  end

  test "an expired file is a 404 and a warning", %{conn: conn} do
    Application.put_env(:marskal, MarskalWeb.SecurityTxt,
      contact: "mailto:security@example.com",
      expires: "2020-01-01T00:00:00Z"
    )

    log =
      capture_log(fn ->
        assert response(get(conn, ~p"/.well-known/security.txt"), 404) == ""
      end)

    assert log =~ "SECURITY_TXT_EXPIRES has passed"
  end
end
