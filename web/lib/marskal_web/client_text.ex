defmodule MarskalWeb.ClientText do
  @moduledoc """
  The text the Svelte pages show, from the Gettext catalogues (ADR 0028,
  ADR 0043).

  A page writes `t("Add a task")` or `nt("1 task", "%{count} tasks", n)`
  with literal strings, from `assets/svelte/lib/text.ts`. At compile time
  this module reads those calls out of `assets/svelte`, so `mix
  gettext.extract` puts them in `default.pot` beside the server's. Each
  Inertia page gets the current locale's translations of them as the shared
  `text` prop (`catalogue/0`), and `text.ts` reads it.

  A call the scan cannot read (a variable, or a string in single quotes) is
  not extracted, and shows untranslated.
  """

  use Gettext, backend: MarskalWeb.Gettext

  @root Path.expand("../../assets/svelte", __DIR__)
  @files Path.wildcard(Path.join(@root, "**/*.{svelte,ts}"))

  for file <- @files, do: @external_resource(file)

  # A quoted string, with escapes.
  @string ~S{"((?:[^"\\]|\\.)*)"}
  @singular Regex.compile!(~S{(?<![\w.$])t\(\s*} <> @string)
  @plural Regex.compile!(~S{(?<![\w.$])nt\(\s*} <> @string <> ~S{\s*,\s*} <> @string)

  unescape = fn string -> Jason.decode!(~s("#{string}")) end

  sources = Enum.map(@files, &File.read!/1)

  @singulars sources
             |> Enum.flat_map(&Regex.scan(@singular, &1, capture: :all_but_first))
             |> Enum.map(fn [msgid] -> unescape.(msgid) end)
             |> Enum.uniq()
             |> Enum.sort()

  @plurals sources
           |> Enum.flat_map(&Regex.scan(@plural, &1, capture: :all_but_first))
           |> Enum.map(fn [msgid, plural] -> {unescape.(msgid), unescape.(plural)} end)
           |> Enum.uniq()
           |> Enum.sort()

  # One clause per message, so `gettext_noop` sees each as a literal and
  # extraction finds it.
  for msgid <- @singulars do
    defp extract(unquote(msgid)), do: gettext_noop(unquote(msgid))
  end

  for {msgid, plural} <- @plurals do
    defp extract({unquote(msgid), unquote(plural)}),
      do: ngettext_noop(unquote(msgid), unquote(plural))
  end

  # Keeps `extract/1` from being unused; it exists for the extractor.
  @doc false
  def extracted, do: Enum.map(@singulars, &extract/1) ++ Enum.map(@plurals, &extract/1)

  @doc "The messages the Svelte pages use, as scanned at compile time."
  def messages, do: %{singular: @singulars, plural: @plurals}

  @doc """
  The client catalogue for the current Gettext locale:

  - `messages`: each singular msgid to its translation.
  - `plurals`: each singular msgid to its plural forms, in the locale's
    order.
  - `pluralIndex`: the form for each count from 0 to 199. A larger count
    uses the entry for 100 plus its last two digits, which gives the same
    form under every Gettext plural rule.
  """
  def catalogue do
    locale = Gettext.get_locale(MarskalWeb.Gettext)
    nplurals = Gettext.Plural.nplurals(Gettext.Plural.init(%{locale: locale}))

    %{
      locale: locale,
      messages:
        Map.new(@singulars, &{&1, Gettext.gettext(MarskalWeb.Gettext, &1, placeholders(&1))}),
      plurals:
        Map.new(@plurals, fn {msgid, plural} ->
          {msgid, Enum.map(0..(nplurals - 1), &plural_form(msgid, plural, locale, &1))}
        end),
      pluralIndex:
        Enum.map(0..199, &Gettext.Plural.plural(Gettext.Plural.init(%{locale: locale}), &1))
    }
  end

  # The form at `index`, found by asking for a count that selects it, the
  # largest such, so its digits are unlikely to appear in the text. The
  # placeholders stay in, for the client to fill: Gettext fills %{count}
  # with that count, which is put back.
  defp plural_form(msgid, plural, locale, index) do
    plural_state = Gettext.Plural.init(%{locale: locale})
    count = Enum.find(199..0//-1, 1, &(Gettext.Plural.plural(plural_state, &1) == index))

    MarskalWeb.Gettext
    |> Gettext.dpngettext(
      "default",
      nil,
      msgid,
      plural,
      count,
      Map.delete(placeholders(msgid <> plural), :count)
    )
    |> String.replace(Integer.to_string(count), "%{count}")
  end

  # Bindings that fill each %{name} with itself, so it reaches the client
  # unfilled. A plural form leaves %{count} out, for Gettext to fill.
  defp placeholders(text) do
    ~r/%\{(\w+)\}/
    |> Regex.scan(text, capture: :all_but_first)
    |> Map.new(fn [name] -> {String.to_atom(name), "%{#{name}}"} end)
  end
end
