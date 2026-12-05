<script lang="ts">
  // A task's or project's notes (MarskalWeb.FormattedNotes.block/1), as
  // the server renders them: Marskal.Notes.html/1 sanitizes the Markdown.
  let { html, class: className = "notes" }: { html: string; class?: string } = $props()
</script>

<div class={["formatted-notes", className]}>{@html html}</div>

<style>
  .formatted-notes :global {
    :is(p, ul, ol) {
      margin: 0 0 0.35rem;
    }

    :is(p, ul, ol):last-child {
      margin-bottom: 0;
    }

    :is(ul, ol) {
      padding-left: 1.25rem;
    }

    a {
      color: var(--accent);
    }

    /* A wide table scrolls inside its own box instead of widening the row
       or pane it sits in. */
    table {
      display: block;
      max-width: 100%;
      overflow-x: auto;
      margin: 0 0 0.35rem;
      border-collapse: collapse;
      font-size: 0.9em;
    }

    table:last-child {
      margin-bottom: 0;
    }

    :is(th, td) {
      padding: 0.25rem 0.6rem;
      border: 1px solid var(--border);
      vertical-align: top;
    }

    th {
      background: color-mix(in srgb, var(--text) 7%, transparent);
      font-weight: 600;
      text-align: left;
    }

    tbody tr:nth-child(even) {
      background: color-mix(in srgb, var(--text) 3%, transparent);
    }

    th[align="center"] {
      text-align: center;
    }

    th[align="right"] {
      text-align: right;
    }

    :is(code, pre) {
      font-family: var(--font-mono);
      font-size: 0.9em;
    }

    pre {
      margin: 0 0 0.35rem;
      overflow-x: auto;
      line-height: 1.25;
    }

    pre:last-child {
      margin-bottom: 0;
    }
  }
</style>
