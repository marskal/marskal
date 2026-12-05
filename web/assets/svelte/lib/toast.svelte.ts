// Notices the shell shows: the server's flash, and messages a page or the
// shell raises itself, such as a refused write. A notice clears itself
// after a while unless the pointer or focus is on it; an error stays until
// it is closed.
export type Toast = { id: number; kind: "info" | "error"; message: string }

let next = 0
export const toasts: Toast[] = $state([])

/** Shows a notice, unless the same one is showing already. */
export function toast(kind: Toast["kind"], message: string) {
  if (toasts.some((t) => t.kind === kind && t.message === message)) return
  toasts.push({ id: ++next, kind, message })
}

export function dismiss(id: number) {
  const index = toasts.findIndex((t) => t.id === id)
  if (index >= 0) toasts.splice(index, 1)
}
