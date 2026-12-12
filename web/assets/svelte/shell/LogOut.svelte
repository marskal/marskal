<script lang="ts">
  // Log out: a DELETE sent as a plain form, so the browser follows the
  // server's redirect to the login page as a full page load. An Inertia
  // request would follow it as another DELETE (MarskalWeb.UserSessionController).
  import type { Snippet } from "svelte"

  let { children }: { children: Snippet } = $props()

  const csrfToken = document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')?.content ?? ""
</script>

<form method="post" action="/users/log-out">
  <input type="hidden" name="_method" value="delete" />
  <input type="hidden" name="_csrf_token" value={csrfToken} />
  <button type="submit">{@render children()}</button>
</form>

<style>
  /* It looks like the account links beside it. */
  form {
    display: contents;
  }

  button {
    display: inline-flex;
    align-items: center;
    gap: 0.4rem;
    padding: 0;
    border: 0;
    background: none;
    color: inherit;
    font: inherit;
    text-align: start;
    cursor: pointer;
  }
</style>
