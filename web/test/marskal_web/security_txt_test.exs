defmodule MarskalWeb.SecurityTxtTest do
  use ExUnit.Case, async: true

  alias MarskalWeb.SecurityTxt

  @contact "mailto:security@example.com"
  @expires "2027-01-01T00:00:00Z"
  @now ~U[2026-12-20 00:00:00Z]

  test "an unconfigured server has no file" do
    assert render([]) == :unconfigured
    assert render(contact: "  ", expires: " \n") == :unconfigured
  end

  test "contact and expiry together are the file" do
    assert {:ok, body} =
             render(
               contact:
                 "mailto:security@example.com https://example.com/security tel:+1-201-555-0123",
               expires: "2027-06-01T12:00:00+02:00"
             )

    assert body == """
           Contact: mailto:security@example.com
           Contact: https://example.com/security
           Contact: tel:+1-201-555-0123
           Expires: 2027-06-01T12:00:00+02:00
           """
  end

  test "a lowercase z in the expiry is written as Z" do
    assert {:ok, body} = render(contact: @contact, expires: "2027-01-01T00:00:00z")
    assert body =~ "Expires: 2027-01-01T00:00:00Z\n"
  end

  test "optional fields are written in registry order" do
    assert {:ok, body} =
             render(
               contact: @contact,
               expires: @expires,
               encryption: "https://example.com/pgp-key.txt",
               acknowledgments: "https://example.com/hall-of-fame.html",
               preferred_languages: "en, da",
               canonical: "https://example.com/.well-known/security.txt",
               policy: "https://example.com/policy.html https://example.com/policy-da.html",
               hiring: "https://example.com/jobs.html",
               csaf: "https://example.com/.well-known/csaf/provider-metadata.json",
               bug_bounty: "false"
             )

    assert body == """
           Contact: mailto:security@example.com
           Expires: 2027-01-01T00:00:00Z
           Encryption: https://example.com/pgp-key.txt
           Acknowledgments: https://example.com/hall-of-fame.html
           Preferred-Languages: en, da
           Canonical: https://example.com/.well-known/security.txt
           Policy: https://example.com/policy.html
           Policy: https://example.com/policy-da.html
           Hiring: https://example.com/jobs.html
           CSAF: https://example.com/.well-known/csaf/provider-metadata.json
           Bug-Bounty: False
           """
  end

  test "a contact without an expiry is not a file" do
    assert {:error, reason} = render(contact: @contact)
    assert reason =~ "SECURITY_TXT_EXPIRES"
  end

  test "an expiry without a contact is not a file" do
    assert {:error, reason} = render(expires: @expires)
    assert reason =~ "SECURITY_TXT_CONTACT"
  end

  test "a contact has to be a mailto, tel, or https URI" do
    for contact <- [
          "security@example.com",
          "http://example.com/security",
          "mailto:security",
          "tel:call"
        ] do
      assert {:error, reason} = render(contact: contact, expires: @expires)
      assert reason =~ "SECURITY_TXT_CONTACT"
    end
  end

  test "an expiry has to be a date and time with a timezone" do
    for expires <- [
          "2027-01-01",
          "2027-01-01T00:00:00",
          "2027-01-01 00:00:00Z",
          "2027-01-01T00:00:00,5Z",
          "2027-01-01T00:00:00+0200",
          "2027-01-01T00:00:00+02",
          "-2027-01-01T00:00:00Z",
          "2027-02-30T00:00:00Z",
          "next year"
        ] do
      assert {:error, reason} = render(contact: @contact, expires: expires)
      assert reason =~ "SECURITY_TXT_EXPIRES"
    end
  end

  test "an invalid optional field keeps the file unpublished" do
    assert {:error, reason} =
             render(
               contact: @contact,
               expires: @expires,
               policy: "http://example.com/policy.html"
             )

    assert reason =~ "SECURITY_TXT_POLICY"

    assert {:error, reason} =
             render(
               contact: @contact,
               expires: @expires,
               preferred_languages: "English"
             )

    assert reason =~ "SECURITY_TXT_PREFERRED_LANGUAGES"

    assert {:error, reason} =
             render(contact: @contact, expires: @expires, bug_bounty: "yes")

    assert reason =~ "SECURITY_TXT_BUG_BOUNTY"
  end

  test "Bug-Bounty accepts either capitalization" do
    assert {:ok, body} =
             render(contact: @contact, expires: @expires, bug_bounty: "TRUE")

    assert body =~ "Bug-Bounty: True\n"
  end

  test "a file is published until its expiry" do
    config = [contact: @contact, expires: "2027-01-01T02:00:00+02:00"]

    assert {:ok, _body} = SecurityTxt.render(config, ~U[2026-12-31 23:59:59Z])
    assert {:error, reason} = SecurityTxt.render(config, ~U[2027-01-01 00:00:00Z])
    assert reason =~ "SECURITY_TXT_EXPIRES has passed"
  end

  defp render(config), do: SecurityTxt.render(config, @now)
end
