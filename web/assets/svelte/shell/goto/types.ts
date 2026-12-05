// A Go to result (MarskalWeb.Shell.GoToController): a view, by its key, or
// a folder, project, or tag, by its id, with its path of names.
export type Target = {
  type: "view" | "project" | "folder" | "tag"
  id: string
  path: string[]
  state: string | null
  hidden: boolean
}
