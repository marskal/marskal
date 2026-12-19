// A board's sections, a project's (ADR 0041) or a tag's (ADR 0044), as the
// page has them, and the writes that change them, under the page's path
// (MarskalWeb.ProjectPageController, MarskalWeb.TagPageController). Each shows at
// once on the page's `sections` prop and answers with the page's fresh
// props; a refused one says why and reloads what the page shows.
import { router } from "@inertiajs/svelte"
import { reloadLive, write, type WriteResult } from "../../lib/live"
import { t } from "../../lib/text"
import { toast } from "../../lib/toast.svelte"
import { uuidv7 } from "../../lib/uuidv7"

export type Section = { id: string; name: string }

/** How a project or a tag is drawn. */
export type Layout = "list" | "board"

export type SectionWrites = ReturnType<typeof sectionWrites>

const patch = (change: (sections: Section[]) => Section[]) =>
  router.replaceProp("sections", (old: Section[]) => change(old))

function settle(result: WriteResult, fallback: string): WriteResult {
  if (!result.ok) {
    toast("error", result.errors.message || fallback)
    reloadLive()
  }
  return result
}

/** `sections` with `id` moved right after `after_id` (null: first). */
export function moveAfter(sections: Section[], id: string, after_id: string | null): Section[] {
  const moving = sections.find((section) => section.id === id)
  if (!moving) return sections
  const rest = sections.filter((section) => section.id !== id)
  const index = after_id ? rest.findIndex((section) => section.id === after_id) + 1 : 0
  return [...rest.slice(0, index), moving, ...rest.slice(index)]
}

/**
 * The section a dragged one (`id`) follows, dropped `before` or after
 * section `onto` (null: first); undefined when that is where it is.
 */
export function afterForDrop(sections: Section[], id: string, onto: string, before: boolean): string | null | undefined {
  const others = sections.filter((section) => section.id !== id)
  const index = others.findIndex((section) => section.id === onto)
  const after = before ? (others[index - 1]?.id ?? null) : onto
  const now = sections.findIndex((section) => section.id === id)
  return (sections[now - 1]?.id ?? null) === after ? undefined : after
}

/** The writes of a project page at `base` (`/projects/:id`). */
export function sectionWrites(base: string) {
  return {
    /** A new section, last. A refused name is the caller's to show. */
    async add(name: string) {
      const id = uuidv7()
      patch((sections) => [...sections, { id, name: name.trim() }])
      const result = await write(`${base}/sections`, { section_id: id, name, command_id: uuidv7() })
      if (!result.ok) patch((sections) => sections.filter((section) => section.id !== id))
      return result
    },

    async rename(id: string, name: string) {
      patch((sections) => sections.map((section) => (section.id === id ? { ...section, name: name.trim() } : section)))
      return settle(await write(`${base}/sections/${id}/name`, { name }), t("Could not rename the section."))
    },

    async move(id: string, after_id: string | null) {
      patch((sections) => moveAfter(sections, id, after_id))
      return settle(await write(`${base}/sections/${id}/place`, { after_id }), t("Could not move the section."))
    },

    async remove(id: string) {
      patch((sections) => sections.filter((section) => section.id !== id))
      const result = settle(
        await write(`${base}/sections/${id}`, {}, { method: "DELETE" }),
        t("Could not remove the section."),
      )
      if (result.ok) toast("info", t("Section removed. Its tasks are in the backlog."))
      return result
    },
  }
}
