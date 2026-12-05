<script lang="ts">
  // When the record was made, last changed, and first resolved.
  import { t } from "../../lib/text"
  import type { Meta } from "./types"

  let { meta }: { meta: Meta } = $props()
</script>

<dl class="meta">
  <div>
    <dt>{t("Created")}</dt>
    <dd>{meta.created ?? ""}</dd>
  </div>
  <div>
    <dt>{t("Updated")}</dt>
    <dd>{meta.updated ?? ""}</dd>
  </div>
  {#if meta.resolved}
    <div>
      <dt>{t("First resolved")}</dt>
      <dd>{meta.resolved}</dd>
    </div>
  {/if}
</dl>
