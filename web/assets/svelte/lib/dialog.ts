// closedby="any" closes a modal dialog on a click outside it. Safari lacks
// closedby, so this attachment does it there: `<dialog closedby="any"
// {@attach lightDismiss}>`. The press and the release must both be
// outside, so a text selection dragged out of the dialog does not close
// it. The test is the pointer's position, because the dialog is also the
// target of a click on its own padding.
import type { Attachment } from "svelte/attachments"

const supported = "closedBy" in HTMLDialogElement.prototype

export const lightDismiss: Attachment<HTMLDialogElement> = (dialog) => {
  if (supported) return

  const outside = (event: PointerEvent) => {
    if (event.target !== dialog) return false
    const box = dialog.getBoundingClientRect()
    return event.clientX < box.left || event.clientX > box.right || event.clientY < box.top || event.clientY > box.bottom
  }
  let pressed = false
  const down = (event: PointerEvent) => (pressed = outside(event))
  const up = (event: PointerEvent) => {
    if (pressed && outside(event)) dialog.close()
    pressed = false
  }
  dialog.addEventListener("pointerdown", down)
  dialog.addEventListener("pointerup", up)
  return () => {
    dialog.removeEventListener("pointerdown", down)
    dialog.removeEventListener("pointerup", up)
  }
}
