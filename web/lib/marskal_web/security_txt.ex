defmodule MarskalWeb.SecurityTxt do
  @moduledoc """
  `/.well-known/security.txt` (RFC 9116) from the operator's settings.

  The file is published only when a contact and an expiry are both set,
  the expiry has not passed, and every value that is set is valid. An
  unconfigured server has no file. The fields are the ones in the IANA
  security.txt registry.
  """

  @keys [
    :contact,
    :expires,
    :encryption,
    :acknowledgments,
    :preferred_languages,
    :canonical,
    :policy,
    :hiring,
    :csaf,
    :bug_bounty
  ]

  # DateTime.from_iso8601/1 reads more of ISO 8601 than RFC 3339 allows: a
  # space for the T, a comma fraction, an offset without its colon.
  @rfc3339 ~r/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})\z/

  @doc """
  The response body, or `:unconfigured` when no setting is present.

  `{:error, reason}` means a setting is present and the file would not
  be a valid security.txt, or has expired by `now`, so the server does not
  publish it. `config` is the `SECURITY_TXT_*` values from the environment.
  """
  def render(config \\ Application.get_env(:marskal, __MODULE__, []), now \\ DateTime.utc_now()) do
    values = Map.new(config)

    if unconfigured?(values) do
      :unconfigured
    else
      assemble(values, now)
    end
  end

  defp unconfigured?(values) do
    Enum.all?(@keys, fn key -> blank?(values[key]) end)
  end

  defp assemble(values, now) do
    with {:ok, contacts} <- contacts(values[:contact]),
         {:ok, expires} <- expires(values[:expires], now),
         {:ok, encryption} <-
           links(values[:encryption], "Encryption", "SECURITY_TXT_ENCRYPTION"),
         {:ok, acknowledgments} <-
           links(values[:acknowledgments], "Acknowledgments", "SECURITY_TXT_ACKNOWLEDGMENTS"),
         {:ok, languages} <- languages(values[:preferred_languages]),
         {:ok, canonical} <- links(values[:canonical], "Canonical", "SECURITY_TXT_CANONICAL"),
         {:ok, policy} <- links(values[:policy], "Policy", "SECURITY_TXT_POLICY"),
         {:ok, hiring} <- links(values[:hiring], "Hiring", "SECURITY_TXT_HIRING"),
         {:ok, csaf} <- links(values[:csaf], "CSAF", "SECURITY_TXT_CSAF"),
         {:ok, bounty} <- bounty(values[:bug_bounty]) do
      lines =
        Enum.map(contacts, &field("Contact", &1)) ++
          [field("Expires", expires)] ++
          encryption ++
          acknowledgments ++
          languages ++ canonical ++ policy ++ hiring ++ csaf ++ bounty

      {:ok, Enum.join(lines, "\n") <> "\n"}
    end
  end

  defp field(name, value), do: "#{name}: #{value}"

  defp contacts(value) do
    case tokens(value) do
      [] ->
        {:error, "SECURITY_TXT_CONTACT must be set"}

      uris ->
        case Enum.find(uris, &(not contact_uri?(&1))) do
          nil -> {:ok, uris}
          bad -> {:error, invalid(bad, "SECURITY_TXT_CONTACT", "a mailto, tel, or https URI")}
        end
    end
  end

  defp expires(value, now) do
    if blank?(value) do
      {:error, "SECURITY_TXT_EXPIRES must be set"}
    else
      # RFC 3339 allows a lowercase "z". Elixir's parser accepts "Z".
      candidate = value |> String.trim() |> String.replace_suffix("z", "Z")

      with true <- String.match?(candidate, @rfc3339),
           {:ok, datetime, _offset} <- DateTime.from_iso8601(candidate) do
        unexpired(candidate, datetime, now)
      else
        _ -> {:error, "SECURITY_TXT_EXPIRES must be an RFC 3339 date and time"}
      end
    end
  end

  defp unexpired(value, datetime, now) do
    if DateTime.after?(datetime, now) do
      {:ok, value}
    else
      {:error, "SECURITY_TXT_EXPIRES has passed (#{value})"}
    end
  end

  defp links(value, name, var) do
    case tokens(value) do
      [] ->
        {:ok, []}

      uris ->
        case Enum.find(uris, &(not link_uri?(&1))) do
          nil -> {:ok, Enum.map(uris, &field(name, &1))}
          bad -> {:error, invalid(bad, var, "an https URI")}
        end
    end
  end

  defp languages(value) do
    if blank?(value) do
      {:ok, []}
    else
      tags = value |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

      if tags != [] and Enum.all?(tags, &language_tag?/1) do
        {:ok, [field("Preferred-Languages", Enum.join(tags, ", "))]}
      else
        {:error, "SECURITY_TXT_PREFERRED_LANGUAGES must be language tags separated by commas"}
      end
    end
  end

  defp bounty(nil), do: {:ok, []}

  defp bounty(value) when is_binary(value) do
    case value |> String.trim() |> String.downcase() do
      "" -> {:ok, []}
      "true" -> {:ok, [field("Bug-Bounty", "True")]}
      "false" -> {:ok, [field("Bug-Bounty", "False")]}
      _ -> {:error, "SECURITY_TXT_BUG_BOUNTY must be true or false"}
    end
  end

  defp contact_uri?(value) do
    case parse_uri(value) do
      {:ok, %URI{scheme: "https"} = uri} -> https?(uri)
      {:ok, %URI{scheme: "mailto"} = uri} -> mailto?(uri)
      {:ok, %URI{scheme: "tel"} = uri} -> tel?(uri)
      _ -> false
    end
  end

  defp link_uri?(value) do
    case parse_uri(value) do
      {:ok, %URI{scheme: "https"} = uri} -> https?(uri)
      _ -> false
    end
  end

  # A field value is one line. Control characters and spaces would break it.
  defp parse_uri(value) do
    if String.valid?(value) and not String.match?(value, ~r/[[:cntrl:][:space:]]/u) do
      URI.new(value)
    else
      :error
    end
  end

  defp https?(%URI{host: host}) when is_binary(host) and host != "", do: true
  defp https?(_uri), do: false

  defp mailto?(%URI{path: path, query: query}) do
    emailish?(path) or emailish?(query)
  end

  defp emailish?(value) when is_binary(value), do: String.contains?(value, "@")
  defp emailish?(_value), do: false

  defp tel?(%URI{path: path}) when is_binary(path), do: String.match?(path, ~r/\d/u)
  defp tel?(_uri), do: false

  # A primary language subtag is two or three letters (RFC 5646), then
  # optional subtags, so "en" and "da-DK" pass and "English" does not.
  defp language_tag?(tag) do
    String.match?(tag, ~r/^[A-Za-z]{2,3}(?:-[A-Za-z0-9]{1,8})*$/u)
  end

  defp tokens(nil), do: []

  defp tokens(value) when is_binary(value) do
    String.split(value, ~r/[[:space:]]+/u, trim: true)
  end

  defp blank?(nil), do: true
  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(_value), do: false

  defp invalid(value, var, requirement) do
    shown = if String.length(value) > 80, do: String.slice(value, 0, 80) <> "…", else: value
    "#{var}: #{inspect(shown)} must be #{requirement}"
  end
end
