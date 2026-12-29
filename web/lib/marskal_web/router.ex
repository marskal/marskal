defmodule MarskalWeb.Router do
  use MarskalWeb, :router

  import MarskalWeb.UserAuth
  import Phoenix.LiveDashboard.Router

  pipeline :browser do
    # JSON for the Inertia pages' and the shell's writes (lib/live.ts).
    plug :accepts, ["html", "json"]
    plug MarskalWeb.SecurityHeaders
    plug MarskalWeb.FetchMetadata
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {MarskalWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :fetch_current_scope_for_user
  end

  # Inertia + Svelte (ADR 0043): its own root layout and bundle.
  pipeline :inertia do
    plug Inertia.Plug
    plug MarskalWeb.InertiaShared
    plug :put_root_layout, html: {MarskalWeb.Layouts, :inertia_root}
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug MarskalWeb.SecurityHeaders
  end

  # No session: a monitor would otherwise collect a cookie on every check.
  # `devenv up` probes this path too.
  pipeline :health do
    plug MarskalWeb.SecurityHeaders
  end

  scope "/", MarskalWeb do
    pipe_through :health

    get "/up", HealthController, :show
    get "/.well-known/security.txt", SecurityTxtController, :show
  end

  pipeline :api_auth do
    plug :accepts, ["json"]
    plug MarskalWeb.SecurityHeaders
    plug MarskalWeb.ClientVersion
    plug MarskalWeb.APIAuth
  end

  # The event stream answers text/event-stream, not JSON (ADR 0030).
  pipeline :api_events do
    plug MarskalWeb.SecurityHeaders
    plug MarskalWeb.ClientVersion
    plug MarskalWeb.APIAuth
  end

  scope "/api/v1", MarskalWeb do
    pipe_through :api_auth

    get "/sync/pull", SyncController, :pull
    post "/sync/push", SyncController, :push
  end

  scope "/api/v1", MarskalWeb do
    pipe_through :api_events

    get "/sync/events", SyncController, :events
  end

  # Hydra serves the OAuth metadata, the web app the resource's (ADR 0021).
  scope "/", MarskalWeb do
    pipe_through :api

    get "/.well-known/oauth-authorization-server", OAuthController, :metadata
    get "/.well-known/oauth-protected-resource", OAuthController, :resource_metadata
  end

  # Enable Swoosh mailbox preview in development
  if Application.compile_env(:marskal, :dev_routes) do
    scope "/dev" do
      # Without SecurityHeaders: it frames each message and inlines its styles.
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  scope "/dev" do
    pipe_through [:browser, :require_authenticated_user, :require_superuser]

    live_dashboard "/dashboard", metrics: MarskalWeb.Telemetry, csp_nonce_assign_key: :csp_nonce
  end

  ## Authentication routes

  scope "/", MarskalWeb do
    pipe_through [:browser, :require_authenticated_user]

    # Hydra's login endpoint (ADR 0021).
    get "/oauth/login", OAuthController, :login

    post "/imports", ImportBatchController, :create
    get "/imports/todoist", ImportBatchController, :todoist
    get "/imports/todoist/callback", ImportBatchController, :todoist_callback
    post "/imports/:id/apply", ImportBatchController, :apply
    get "/tasks/:id", TaskController, :show
    get "/", PageController, :home
    get "/next", PageController, :next
    get "/next/*path", PageController, :next

    live_session :require_authenticated_user,
      on_mount: [
        {MarskalWeb.UserAuth, :require_authenticated},
        {MarskalWeb.StaticChanged, :default}
      ] do
      live "/imports", ImportLive, :index
      live "/imports/new", ImportLive, :new
      live "/imports/trello", ImportLive, :trello
      live "/imports/taskpaper", ImportLive, :taskpaper
      live "/imports/:id", ImportLive, :show
      live "/device", DeviceLive, :verify
      live "/device/done", DeviceLive, :done
      live "/oauth/error", DeviceLive, :error
      live "/oauth/consent", ConsentLive, :show
      live "/users/settings", UserLive.Settings, :edit
    end

    post "/users/update-password", UserSessionController, :update_password
  end

  # The pages people work in: Inertia and Svelte (ADR 0043).
  scope "/", MarskalWeb do
    pipe_through [:browser, :require_authenticated_user, :inertia]

    get "/projects/:id", ProjectPageController, :show
    post "/projects/:id/tasks", ProjectPageController, :create_task
    post "/projects/:id/tasks/:task_id/state", ProjectPageController, :task_state
    post "/projects/:id/tasks/:task_id/flag", ProjectPageController, :task_flag
    post "/projects/:id/tasks/:task_id/place", ProjectPageController, :place_task
    post "/projects/:id/state", ProjectPageController, :project_state
    post "/projects/:id/reviewed", ProjectPageController, :reviewed
    post "/projects/:id/layout", ProjectPageController, :layout
    post "/projects/:id/sections", ProjectPageController, :create_section
    post "/projects/:id/sections/:section_id/name", ProjectPageController, :rename_section
    post "/projects/:id/sections/:section_id/place", ProjectPageController, :move_section
    delete "/projects/:id/sections/:section_id", ProjectPageController, :delete_section
  end

  # What the Inertia pages' task lists ask about their rows.
  scope "/", MarskalWeb do
    pipe_through [:browser, :require_authenticated_user]

    post "/tasks/lingering", TaskListController, :lingering
  end

  # The Open, Flagged, Inbox, and Agenda pages.
  scope "/", MarskalWeb do
    pipe_through [:browser, :require_authenticated_user, :inertia]

    get "/open", OpenPageController, :open
    post "/open/tasks/:task_id/state", OpenPageController, :task_state, assigns: %{list: :open}
    post "/open/tasks/:task_id/flag", OpenPageController, :task_flag, assigns: %{list: :open}

    get "/flagged", OpenPageController, :flagged

    post "/flagged/tasks/:task_id/state", OpenPageController, :task_state,
      assigns: %{list: :flagged}

    post "/flagged/tasks/:task_id/flag", OpenPageController, :task_flag,
      assigns: %{list: :flagged}

    get "/inbox", InboxPageController, :show
    post "/inbox/tasks", InboxPageController, :create_task
    post "/inbox/tasks/:task_id/state", InboxPageController, :task_state
    post "/inbox/tasks/:task_id/flag", InboxPageController, :task_flag
    post "/inbox/tasks/:task_id/place", InboxPageController, :place_task

    get "/agenda", AgendaPageController, :show
    post "/agenda/:date/tasks/:task_id/state", AgendaPageController, :task_state
    post "/agenda/:date/tasks/:task_id/flag", AgendaPageController, :task_flag
  end

  # The tag, Untagged, and folder pages. Untagged comes before the tag
  # routes, which would take "untagged" for an id.
  scope "/", MarskalWeb do
    pipe_through [:browser, :require_authenticated_user, :inertia]

    get "/tags/untagged", UntaggedPageController, :show
    post "/tags/untagged/tasks/:task_id/state", UntaggedPageController, :task_state
    post "/tags/untagged/tasks/:task_id/flag", UntaggedPageController, :task_flag

    get "/tags/:id", TagPageController, :show
    post "/tags/:id/tasks", TagPageController, :create_task
    post "/tags/:id/tasks/:task_id/state", TagPageController, :task_state
    post "/tags/:id/tasks/:task_id/flag", TagPageController, :task_flag
    post "/tags/:id/tasks/:task_id/place", TagPageController, :place_task
    post "/tags/:id/layout", TagPageController, :layout
    post "/tags/:id/sections", TagPageController, :create_section
    post "/tags/:id/sections/:section_id/name", TagPageController, :rename_section
    post "/tags/:id/sections/:section_id/place", TagPageController, :move_section
    delete "/tags/:id/sections/:section_id", TagPageController, :delete_section
    post "/tags/:id/state", TagPageController, :tag_state
    post "/tags/:id/tags", TagPageController, :create_tag

    get "/folders/:id", FolderPageController, :show
    post "/folders/:id/state", FolderPageController, :folder_state
    post "/folders/:id/folders", FolderPageController, :create_folder
    post "/folders/:id/projects", FolderPageController, :create_project
  end

  # The shell's JSON endpoints (ADR 0043, MarskalWeb.Shell): writes from the
  # sidebar, the inspector, Go to, and quick capture. One scope each.

  # --- Sidebar (MarskalWeb.Shell.NavController) ---
  scope "/shell/nav", MarskalWeb.Shell do
    pipe_through [:browser, :require_authenticated_user]

    post "/move", NavController, :move
    post "/place", NavController, :place
    post "/folders", NavController, :create_folder
    post "/tags", NavController, :create_tag
  end

  # --- end Sidebar ---

  # --- Quick capture (MarskalWeb.Shell.QuickCaptureController); Go to's search is MarskalWeb.SearchChannel ---
  scope "/shell", MarskalWeb.Shell do
    pipe_through [:browser, :require_authenticated_user]

    post "/quick-capture", QuickCaptureController, :create
  end

  # --- end Quick capture ---

  # --- Inspector (MarskalWeb.Shell.InspectorController) ---
  scope "/shell/inspector", MarskalWeb.Shell do
    pipe_through [:browser, :require_authenticated_user]

    post "/draft", InspectorController, :draft
    post "/task/:id/location", InspectorController, :move
    post "/project/:id/review/interval", InspectorController, :review_interval
    post "/project/:id/review/next/preview", InspectorController, :review_next_preview
    post "/project/:id/review/next", InspectorController, :review_next
    post "/project/:id/review/done", InspectorController, :reviewed
    post "/:type/:id/tags/search", InspectorController, :tag_search
    post "/:type/:id/tags/pick", InspectorController, :tag_pick
    post "/:type/:id/tags/:tag_id", InspectorController, :tag
    delete "/:type/:id/tags/:tag_id", InspectorController, :untag
    post "/:type/:id/dates/preview", InspectorController, :date_preview
    post "/:type/:id/dates/calendar", InspectorController, :calendar
    post "/:type/:id/dates/pick", InspectorController, :date_pick
    post "/:type/:id/dates", InspectorController, :date_commit
    post "/:type/:id", InspectorController, :update
    delete "/:type/:id", InspectorController, :delete
  end

  # --- end Inspector ---

  # --- Repeat (MarskalWeb.Shell.RepeatController) ---
  scope "/shell/repeat", MarskalWeb.Shell do
    pipe_through [:browser, :require_authenticated_user]

    post "/:kind/:id/draft", RepeatController, :draft
    get "/:kind/:id/history", RepeatController, :history
    post "/:kind/:id", RepeatController, :save
    post "/:kind/:id/pause", RepeatController, :pause
    post "/:kind/:id/resume", RepeatController, :resume
    delete "/:kind/:id", RepeatController, :stop
  end

  # --- end Repeat ---

  # --- Review page (MarskalWeb.ReviewPageController) ---
  scope "/", MarskalWeb do
    pipe_through [:browser, :require_authenticated_user, :inertia]

    get "/review", ReviewPageController, :index
  end

  # --- end Review page ---

  # Pages that need a recent login. They are a live session of their own,
  # so reaching one is always a request the plug sees, and the login page
  # can send the user back.
  scope "/", MarskalWeb do
    pipe_through [:browser, :require_authenticated_user, :require_sudo_mode]

    live_session :require_sudo_mode,
      on_mount: [
        {MarskalWeb.UserAuth, :require_authenticated},
        {MarskalWeb.StaticChanged, :default}
      ] do
      live "/users/settings/security", UserLive.Security, :edit
      live "/users/settings/confirm-email/:token", UserLive.Security, :confirm_email
    end
  end

  scope "/", MarskalWeb do
    pipe_through [:browser]

    live_session :current_user,
      on_mount: [
        {MarskalWeb.UserAuth, :mount_current_scope},
        {MarskalWeb.StaticChanged, :default}
      ] do
      live "/users/register", UserLive.Registration, :new
      live "/users/log-in", UserLive.Login, :new
      live "/users/check-email", UserLive.CheckEmail, :show
      live "/users/confirm/:token", UserLive.Confirmation, :new
      live "/users/reset-password", UserLive.ForgotPassword, :new
      live "/users/reset-password/:token", UserLive.ResetPassword, :edit
    end

    get "/.well-known/change-password", PageController, :change_password
    post "/users/log-in", UserSessionController, :create
    post "/users/confirm", UserSessionController, :confirm
    delete "/users/log-out", UserSessionController, :delete
  end
end
