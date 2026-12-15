// Which add row is open on the page (components/AddRow.svelte): one at a
// time. Opening another closes this one, unless it holds text.
export const adder = $state({ open: null as string | null })

/** Opens the add row `id` and puts focus in its field. */
export function openAdder(id: string) {
  adder.open = id
  requestAnimationFrame(() => document.querySelector<HTMLElement>(`#${CSS.escape(id)} input[type='text']`)?.focus())
}

export function closeAdder(id: string) {
  if (adder.open === id) adder.open = null
}
