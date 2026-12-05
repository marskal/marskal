<script lang="ts">
  // A one-field add form (the LiveView `add_form` without a draft): a new
  // folder, project, or tag on a page. Enter adds it and the field takes
  // the next one; a refused add says why and keeps the text.
  import { Plus } from "@lucide/svelte"
  import type { WriteResult } from "../lib/live"
  import { t } from "../lib/text"
  import { toast } from "../lib/toast.svelte"

  type Props = {
    id: string
    label: string
    /** The field's name, as the LiveView form had it. */
    name: string
    /** Said when the server gives no reason. */
    failed: string
    onadd: (text: string) => Promise<WriteResult>
  }

  let { id, label, name, failed, onadd }: Props = $props()

  let value = $state("")
  let saving = $state(false)

  async function onsubmit(event: SubmitEvent) {
    event.preventDefault()
    const text = value.trim()
    if (text === "" || saving) return
    saving = true
    const result = await onadd(text)
    saving = false
    if (result.ok) value = ""
    else toast("error", Object.values(result.errors)[0] ?? failed)
  }
</script>

<form {id} class="add-form" {onsubmit}>
  <label for="{id}-{name}" class="sr-only">{label}</label>
  <Plus class="icon add-form__icon" aria-hidden="true" />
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
