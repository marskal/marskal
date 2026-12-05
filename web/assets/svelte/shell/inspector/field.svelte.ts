// A text field that saves as the user types, as the LiveView inspector's
// autosave form did (phx-debounce="300"): a pause, or leaving the field,
// saves what is typed.
//
// The field is the user's while they are in it: a live reload of the
// inspector, from this tab's own writes or from elsewhere, does not touch
// what is typed while it has focus, a save is waiting, or one is on its
// way. Otherwise it shows what is saved. Leaving it puts back the saved
// text, so a title cleared and left is not a rename to nothing.
import { untrack } from "svelte"

export class SavedText {
  value = $state("")

  #saved: () => string
  #save: (value: string) => Promise<string | null>
  #delay: number
  #focused = false
  #timer: ReturnType<typeof setTimeout> | undefined
  #inFlight = 0
  #sent = ""

  /**
   * Made while a component starts, so its effect follows the prop. `save`
   * answers with the text saved, if it has it: the prop catches up a
   * little later.
   */
  constructor(saved: () => string, save: (value: string) => Promise<string | null>, delay = 300) {
    this.#saved = saved
    this.#save = save
    this.#delay = delay

    $effect(() => {
      const text = saved()
      untrack(() => this.#sync(text))
    })

    // A save still waiting when the record goes is still made.
    $effect(() => () => {
      if (this.#timer !== undefined) this.flush()
    })
  }

  oninput = (event: Event) => {
    this.value = (event.currentTarget as HTMLInputElement | HTMLTextAreaElement).value
    clearTimeout(this.#timer)
    this.#timer = setTimeout(() => this.flush(), this.#delay)
  }

  onfocus = () => {
    this.#focused = true
  }

  onblur = () => {
    this.#focused = false
    this.flush()
  }

  /** Sends what is typed now, if it is not what was last sent. */
  flush() {
    clearTimeout(this.#timer)
    this.#timer = undefined
    if (this.value === this.#sent) return this.#sync(this.#saved())

    const value = this.value
    this.#sent = value
    this.#inFlight++
    this.#save(value)
      .catch(() => null)
      .then((text) => {
        this.#inFlight--
        this.#sync(text ?? this.#saved())
      })
  }

  #sync(text: string) {
    if (this.#focused || this.#timer !== undefined || this.#inFlight > 0) return
    this.value = text
    this.#sent = text
  }
}
