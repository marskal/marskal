<script lang="ts">
  // Placeholder: ported from MarskalWeb.RepeatPanel later in this branch.
  // `repeat` is MarskalWeb.Shell.RepeatProps.build/3's answer, from the
  // inspector's props; `kind` and `id` name the task or project.
  let { repeat, kind, id }: { repeat: Record<string, unknown> | null; kind: "task" | "project"; id: string } = $props()
</script>

<div class="repeat-panel" data-kind={kind} data-id={id} data-ready={repeat !== null}></div>
