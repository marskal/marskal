<script lang="ts">
  // A one-field add form: a new folder, project, section, or tag on a
  // page, closed to one "+ New …" row until it is used
  // (components/AddRow.svelte). Open, it shows `icon`: what it adds. Enter
  // adds it and the field takes the next one; a refused add says why and
  // keeps the text.
  import { Plus } from "@lucide/svelte"
  import type { Component } from "svelte"
  import type { WriteResult } from "../lib/live"
  import { t } from "../lib/text"
  import { toast } from "../lib/toast.svelte"
  import AddRow from "./AddRow.svelte"

  type Props = {
    id: string
    label: string
    /** The field's name. */
    name: string
    /** Said when the server gives no reason. */
    failed: string
    onadd: (text: string) => Promise<WriteResult>
    /** What the field adds, shown while it is open. */
    icon?: Component<{ class?: string; "aria-hidden"?: boolean | "true" }>
    /** Called with the text once it is added. */
    onadded?: (text: string) => void
  }

  let { id, label, name, failed, onadd, icon: Icon = Plus, onadded }: Props = $props()

  let value = $state("")
  let saving = $state(false)

  async function onsubmit(event: SubmitEvent) {
    event.preventDefault()
    const text = value.trim()
    if (text === "" || saving) return
    saving = true
    const result = await onadd(text)
    saving = false
    if (result.ok) {
      value = ""
      onadded?.(text)
    } else toast("error", result.errors.message ?? Object.values(result.errors)[0] ?? failed)
  }
</script>

<AddRow {id} {label} keep={value.trim() !== ""}>
<form {id} class="add-form" {onsubmit}>
  <label for="{id}-{name}" class="sr-only">{label}</label>
  <Icon class="icon add-form__icon" aria-hidden="true" />
  <input
    bind:value
    type="text"
    {name}
    id="{id}-{name}"
    placeholder={label}
    autocomplete="off"
    enterkeyhint="done"
    required
  />
  <button type="submit">{t("Add")}</button>
</form>
</AddRow>
