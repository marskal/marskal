<script lang="ts">
  // Light, dark, or the system's scheme, for this browser only. The root
  // layout applies the saved choice before the page paints; this saves a
  // new one. Another tab's choice applies here too.
  import { Moon, Sun, SunMoon } from "@lucide/svelte"
  import { t } from "../lib/text"

  type Theme = "light" | "dark" | "auto"
  const key = "marskal:theme"

  function stored(): Theme {
    try {
      const theme = localStorage.getItem(key)
      return theme === "light" || theme === "dark" ? theme : "auto"
    } catch {
      return "auto"
    }
  }

  let current: Theme = $state(stored())

  function apply(theme: Theme) {
    if (theme === "auto") delete document.documentElement.dataset.theme
    else document.documentElement.dataset.theme = theme
    current = theme
  }

  function choose(theme: Theme) {
    try {
      if (theme === "auto") localStorage.removeItem(key)
      else localStorage.setItem(key, theme)
    } catch {
      // Private windows may refuse storage; the choice holds until reload.
    }
    apply(theme)
  }

  $effect(() => {
    const onStorage = (event: StorageEvent) => {
      if (event.key === key) apply(stored())
    }
    window.addEventListener("storage", onStorage)
    return () => window.removeEventListener("storage", onStorage)
  })

  const choices: { theme: Theme; label: string }[] = [
    { theme: "light", label: t("Light") },
    { theme: "dark", label: t("Dark") },
    { theme: "auto", label: t("Automatic") },
  ]
</script>

<div class="theme-toggle" role="group" aria-label={t("Theme")}>
  {#each choices as { theme, label } (theme)}
    <button type="button" aria-pressed={current === theme} aria-label={label} title={label} onclick={() => choose(theme)}>
      {#if theme === "light"}<Sun class="icon" />{:else if theme === "dark"}<Moon class="icon" />{:else}<SunMoon class="icon" />{/if}
    </button>
  {/each}
</div>
