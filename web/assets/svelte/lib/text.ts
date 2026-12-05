// The text a page shows, from the Gettext catalogues (ADR 0028, ADR 0043).
//
// Write `t("Add a task")` and `nt("1 task", "%{count} tasks", n)` with
// literal strings in double quotes: MarskalWeb.ClientText reads these calls
// out of the source at compile time, so `mix gettext.extract` puts them in
// default.pot, and sends the current locale's translations as the shared
// `text` prop. Whole sentences with %{name} placeholders, never pieces.
import { page } from "@inertiajs/svelte"

type Bindings = Record<string, string | number>

type Catalogue = {
  locale: string
  messages: Record<string, string>
  plurals: Record<string, string[]>
  pluralIndex: number[]
}

function catalogue(): Catalogue | undefined {
  return page.props.text as Catalogue | undefined
}

function fill(text: string, bindings: Bindings): string {
  return text.replace(/%\{(\w+)\}/g, (match, name: string) => (name in bindings ? String(bindings[name]) : match))
}

/** The translation of `msgid`, with its %{name} placeholders filled. */
export function t(msgid: string, bindings: Bindings = {}): string {
  return fill(catalogue()?.messages[msgid] ?? msgid, bindings)
}

/** The form of `msgid`/`plural` for `count`; %{count} is filled too. */
export function nt(msgid: string, plural: string, count: number, bindings: Bindings = {}): string {
  const text = catalogue()
  const forms = text?.plurals[msgid]
  let form: string

  if (text && forms) {
    // Gettext's rules look at the last two digits beyond 100 (ClientText).
    const n = Math.abs(Math.trunc(count))
    const index = text.pluralIndex[n < 200 ? n : 100 + (n % 100)] ?? 0
    form = forms[index] ?? forms[0] ?? msgid
  } else {
    form = count === 1 ? msgid : plural
  }

  return fill(form, { ...bindings, count })
}
