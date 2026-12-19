import Foundation
import MarskalKit
import Observation
import SwiftUI
import UIKit
import WidgetKit

/// The app's state: which server it is signed in to, the local database
/// while the app is in the foreground, and what the lists show.
@Observable @MainActor
final class AppModel {
    private(set) var session: Session?
    private(set) var inbox: [TaskItem] = []
    private(set) var agenda: [AgendaItem] = []
    private(set) var preferences: Preferences?
    private(set) var lastSyncedAt: Date?
    /// Open projects, by title, for moving a task.
    private(set) var projects: [ProjectItem] = []
    /// Folders and projects as the sidebar shows them.
    private(set) var outline = ProjectOutline(folders: [], projects: [])
    private(set) var projectsById: [UUID: ProjectItem] = [:]
    /// Every live folder, dropped ones too.
    private(set) var folders: [FolderItem] = []
    /// Tags as the sidebar shows them.
    private(set) var tagOutline = TagOutline(tags: [])
    /// Counts reloads, so a view that reads the store when it draws, such
    /// as a project's tasks, draws again after a change or a sync.
    private(set) var revision = 0
    private(set) var pending: UInt64 = 0
    private(set) var syncing = false
    /// The last sync could not reach the server. Changes wait in the outbox.
    private(set) var offline = false
    private(set) var signingIn = false
    /// Deferred tasks and projects show in lists (ADR 0006). This device's
    /// choice, as the web app's is the browser's.
    var showsDeferred = UserDefaults.standard.bool(forKey: AppModel.showsDeferredKey) {
        didSet {
            UserDefaults.standard.set(showsDeferred, forKey: AppModel.showsDeferredKey)
            reload()
        }
    }
    private static let showsDeferredKey = "showsDeferred"
    /// Tasks whose subtasks are hidden in an outline. This device's choice,
    /// as the web app keeps it per browser (ADR 0009).
    private(set) var collapsed: Set<UUID> = Set(
        (UserDefaults.standard.stringArray(forKey: AppModel.collapsedKey) ?? []).compactMap(UUID.init(uuidString:)))
    private static let collapsedKey = "collapsedTasks"
    var problem: Problem?
    /// The tab shown, and the views open on the Home tab.
    var tab: AppTab = .home
    var homePath = NavigationPath()
    /// The Inbox's capture sheet, from the app icon's menu.
    var capturing = false
    /// The launch view is open, or a quick action opened another.
    private var started = false
    private var backgroundedAt: Date?
    /// How long the app is away before it opens the launch view again.
    private static let away: TimeInterval = 60 * 60
    /// The version the server last said it needs, when this one is older.
    private(set) var outdated: String?

    private var store: Store?
    private var syncTask: Task<Void, Never>?
    private var soonTask: Task<Void, Never>?
    private var listenTask: Task<Void, Never>?
    private var syncAgain = false
    private let tokens: TokenStore
    static let refreshTask = "app.marskal.ios.sync"

    init(tokens: TokenStore = KeychainTokenStore()) {
        self.tokens = tokens
        // An intent in this process, such as Add to Inbox from Siri,
        // changed the database.
        NotificationCenter.default.addObserver(forName: .marskalStoreChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        NotificationCenter.default.addObserver(forName: .marskalQuickAction, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.performQuickAction() }
        }
        if let saved = AppGroup.server {
            let session = Session(server: saved, tokens: tokens)
            if session.isSignedIn { self.session = session }
        }
        performQuickAction()
    }

    /// The locale dates and text go by: the user's preference, once a sync
    /// has brought it, or the device's (ADR 0027).
    var locale: Locale {
        preferences.map { Locale(identifier: $0.locale) } ?? .current
    }

    /// The zone, week start, and locale dates are picked and shown on.
    var clock: UserClock {
        UserClock(preferences: preferences)
    }

    // MARK: Sign-in

    /// Signs in through the system's web sheet. `authenticate` shows the
    /// URL and returns the callback URL.
    func signIn(address: String, authenticate: (URL) async throws -> URL) async {
        guard let server = ServerAddress.parse(address) else {
            problem = .badAddress
            return
        }

        signingIn = true
        defer { signingIn = false }

        do {
            let signIn = try await SignIn.start(server: server)
            let callback = try await authenticate(signIn.url)
            let new = try await signIn.finish(callback: callback)

            let session = Session(server: server, tokens: tokens)
            await session.signedIn(new, endpoints: signIn.endpoints)
            AppGroup.server = server
            self.session = session
            activate()
        } catch let error as ServerError {
            problem = Problem(error)
        } catch {
            // The user closed the sheet.
        }
    }

    /// Signs out and deletes the local database, with any changes the
    /// server has not taken yet.
    func signOut() async {
        guard let session else { return }
        listenTask?.cancel()
        listenTask = nil
        soonTask?.cancel()
        soonTask = nil
        await syncTask?.value
        store?.close()
        store = nil
        await session.signOut()
        Database.remove(server: session.server)
        AppGroup.server = nil
        WidgetCenter.shared.reloadAllTimelines()
        self.session = nil
        QuickActions.offer(false)
        tab = .home
        homePath = NavigationPath()
        started = false
        inbox = []
        agenda = []
        projects = []
        outline = ProjectOutline(folders: [], projects: [])
        projectsById = [:]
        folders = []
        tagOutline = TagOutline(tags: [])
        offline = false
        preferences = nil
        lastSyncedAt = nil
        pending = 0
    }

    // The grant was revoked or expired. The database stays, with any
    // changes not yet sent: signing in again to this server sends them.
    private func signedOutOnServer() {
        listenTask?.cancel()
        listenTask = nil
        store?.close()
        store = nil
        session = nil
    }

    // MARK: Foreground and background

    /// Opens the database and syncs, as the app comes to the foreground.
    func activate() {
        guard let session else { return }
        if store == nil {
            do {
                store = try Database.open(server: session.server)
            } catch {
                problem = .database
                return
            }
        }
        reload()
        openStartIfAway()
        QuickActions.offer(true)
        sync()
        listen()
    }

    // MARK: Navigation

    /// The view the home view preference names (ADR 0023). Open tasks has
    /// no view here yet, so it opens the Inbox.
    var startRoute: HomeRoute {
        switch preferences?.homeView {
        case .agenda: .agenda
        case .flagged: .flagged
        default: .inbox
        }
    }

    /// Shows a view on the Home tab, with the Home list one step back.
    func open(_ route: HomeRoute) {
        tab = .home
        homePath = NavigationPath([route])
    }

    // At launch, and after a while in the background, as a fresh start.
    private func openStartIfAway() {
        let away = backgroundedAt.map { Date.now.timeIntervalSince($0) >= Self.away } ?? !started
        backgroundedAt = nil
        guard away else { return }
        started = true
        capturing = false
        open(startRoute)
    }

    private func performQuickAction() {
        guard session != nil, let action = QuickActions.pending else { return }
        QuickActions.pending = nil
        // It chose where to go: the launch view does not take over after it.
        started = true
        backgroundedAt = nil
        switch action {
        case .capture:
            open(.inbox)
            capturing = true
        case .inbox: open(.inbox)
        case .agenda: open(.agenda)
        case .flagged: open(.flagged)
        }
    }

    /// Keeps the sync event stream open while the app is in the foreground,
    /// and pulls when the server's cursor passes ours (ADR 0030).
    private func listen() {
        guard listenTask == nil, let session else { return }
        listenTask = Task { [weak self] in
            await session.listen { [weak self] cursor in
                await self?.changed(on: cursor)
            }
        }
    }

    private func changed(on cursor: Int64) {
        // Our own push comes back too; the cursor shows nothing is new.
        if let ours = try? store?.pullCursor(), cursor <= ours { return }
        sync()
    }

    /// Finishes a sync under way, then closes the database, so the
    /// suspended app holds no lock on the shared file (ADR 0029).
    func deactivate() async {
        let application = UIApplication.shared
        let id = application.beginBackgroundTask(withName: "Close the database")
        backgroundedAt = .now
        listenTask?.cancel()
        listenTask = nil
        // Send what is waiting now rather than when the app comes back.
        soonTask?.cancel()
        soonTask = nil
        if pending > 0 { sync() }
        await syncTask?.value
        store?.close()
        store = nil
        application.endBackgroundTask(id)
    }

    /// A sync from a background refresh task. Opens and closes its own
    /// connection.
    func backgroundSync() async {
        guard let session, store == nil, let store = try? Database.open(server: session.server) else { return }
        _ = try? await session.sync(store)
        store.close()
    }

    // MARK: Sync and reads

    /// Starts a sync. One under way runs again when it finishes, to send
    /// what changed meanwhile. An unreachable server is reported only when
    /// the user asked for the sync; otherwise the app shows it is offline.
    func sync(asked: Bool = false) {
        guard let session, let store else { return }
        guard syncTask == nil else {
            syncAgain = true
            return
        }
        syncing = true
        syncTask = Task {
            do {
                _ = try await session.sync(store)
                offline = false
                outdated = nil
            } catch let error as ServerError {
                switch error {
                case .notSignedIn:
                    signedOutOnServer()
                    problem = .signedOut
                case .network:
                    offline = true
                    if asked { problem = Problem(error) }
                case .clientOutdated(let minimum):
                    // Alert once for each version the server asks for, not on
                    // every automatic sync; a sync the user starts always shows it.
                    if asked || outdated != minimum { problem = Problem(error) }
                    outdated = minimum
                default:
                    problem = Problem(error)
                }
            } catch StoreError.OtherAccount {
                if startOver() {
                    // Into the new database; without one, this does nothing.
                    syncAgain = true
                } else {
                    problem = .otherAccount
                }
            } catch StoreError.Closed {
                // The app went to the background.
            } catch {
                problem = .database
            }
            syncing = false
            syncTask = nil
            reload()
            WidgetCenter.shared.reloadAllTimelines()

            if syncAgain {
                syncAgain = false
                sync()
            }
        }
    }

    /// Deletes the local data of another account on this server and opens
    /// an empty database, for the next sync to fill from a snapshot. Only
    /// when that data has no changes waiting to be sent: those would be
    /// lost, so the user decides. Such data is left when the server ended
    /// a session, as after a revoked grant or a reseeded dev server.
    private func startOver() -> Bool {
        guard let session, let store, (try? store.status().pending) == 0 else { return false }
        store.close()
        self.store = nil
        Database.remove(server: session.server)
        do {
            self.store = try Database.open(server: session.server)
        } catch {
            problem = .database
        }
        return true
    }

    /// Syncs a moment after a change, so a burst of changes goes in one push.
    private func syncSoon() {
        soonTask?.cancel()
        soonTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            soonTask = nil
            sync()
        }
    }

    /// Waits for a sync to finish, for pull to refresh.
    func refresh() async {
        sync(asked: true)
        await syncTask?.value
    }

    // MARK: Changes

    /// Captures a task, with its tags, as one change here; each tag is a
    /// command of its own.
    func capture(_ new: NewTask, tags: [UUID] = []) {
        change { store in
            let id = try store.addTask(new: new)
            for tag in tags {
                try store.tagTask(taskId: id, tagId: tag)
            }
        }
    }

    /// Puts tags on a task and takes others off, as one change here; each
    /// tag is a command of its own.
    func retag(_ task: TaskItem, adding: [UUID], removing: [UUID]) {
        change { store in
            for tag in adding {
                try store.tagTask(taskId: task.id, tagId: tag)
            }
            for tag in removing {
                try store.untagTask(taskId: task.id, tagId: tag)
            }
        }
    }

    /// Marks a task Done, Dropped, or To-Do again.
    func setState(_ task: TaskItem, _ state: TaskState) {
        change { try $0.setTaskState(id: task.id, state: state) }
    }

    /// Moves a task to the Inbox, No project, or a project.
    func move(_ task: TaskItem, to location: Location) {
        change { try $0.moveTask(id: task.id, location: location) }
    }

    /// Changes a task's title, notes, URL, flag, or dates, as one command.
    func edit(_ task: TaskItem, _ changes: [TaskChange]) {
        change { try $0.editTask(id: task.id, changes: changes) }
    }

    /// Creates a project.
    func addProject(_ new: NewProject) {
        change { _ = try $0.addProject(new: new) }
    }

    /// Marks a project Done, Dropped, or To-Do again. Its tasks go with it.
    func setState(_ project: ProjectItem, _ state: TaskState) {
        change { try $0.setProjectState(id: project.id, state: state) }
    }

    /// Changes a project's title, notes, URL, flag, dates, or folder, as one
    /// command.
    func edit(_ project: ProjectItem, _ changes: [ProjectChange]) {
        change { try $0.editProject(id: project.id, changes: changes) }
    }

    /// Makes a task the last subtask of the task above it.
    func indent(_ task: TaskItem) {
        change { try $0.indentTask(id: task.id) }
    }

    /// Moves a subtask out of its parent, to just after it.
    func outdent(_ task: TaskItem) {
        change { try $0.outdentTask(id: task.id) }
    }

    /// Shows or hides a task's subtasks.
    func toggleCollapsed(_ task: TaskItem) {
        if collapsed.remove(task.id) == nil { collapsed.insert(task.id) }
        UserDefaults.standard.set(collapsed.map(\.uuidString), forKey: AppModel.collapsedKey)
    }

    /// Deletes a task and its subtasks.
    func delete(_ task: TaskItem) {
        change { try $0.deleteTask(id: task.id) }
    }

    // Applies a change here, where it shows at once, and sends it soon.
    private func change(_ apply: (Store) throws -> Void) {
        guard let store else { return }
        do {
            try apply(store)
        } catch StoreError.Invalid(let message), StoreError.NotFound(let message) {
            problem = .invalid(message)
        } catch {
            problem = .database
        }
        reload()
        WidgetCenter.shared.reloadAllTimelines()
        syncSoon()
    }

    /// A task, Done and Dropped ones too, or `nil` once it is deleted.
    func task(_ id: UUID) -> TaskItem? {
        _ = revision
        guard let store else { return nil }
        return try? store.task(id: id)
    }

    /// The open tasks in the Inbox, in No project, or in a project, in
    /// outline order. Deferred ones only while they are shown.
    func tasks(at location: Location) -> [TaskItem] {
        shown(allTasks(at: location))
    }

    /// Whether the Inbox, No project, or a project has open tasks that are
    /// hidden because they are deferred.
    func hidesDeferred(at location: Location) -> Bool {
        !showsDeferred && allTasks(at: location).contains(where: \.deferred)
    }

    private func allTasks(at location: Location) -> [TaskItem] {
        _ = revision
        guard let store else { return [] }
        let filter: TaskFilter = switch location {
        case .inbox: .inbox
        case .noProject: .noProject
        case .project(let id): .project(id: id)
        }
        return (try? store.tasks(filter: filter)) ?? []
    }

    /// Leaves out deferred tasks unless they are shown. A deferred task's
    /// subtasks are deferred too, so an outline loses whole branches.
    private func shown(_ tasks: [TaskItem]) -> [TaskItem] {
        showsDeferred ? tasks : tasks.filter { !$0.deferred }
    }

    /// Open tasks with a tag or one inside it, newest first.
    func tasks(withTag id: UUID) -> [TaskItem] {
        _ = revision
        guard let store else { return [] }
        return shown((try? store.tasks(filter: .tag(id: id))) ?? [])
    }

    /// Open tasks flagged by themselves or by their project, the Inbox's
    /// included (ADR 0025). Flat: a parent task does not flag its subtasks.
    /// Deferred and unavailable ones only while deferred ones are shown.
    var flagged: [TaskItem] {
        _ = revision
        guard let store else { return [] }
        return (try? store.tasks(filter: .flagged(unavailable: showsDeferred))) ?? []
    }

    /// Whether flagged tasks are hidden because they are deferred or
    /// unavailable.
    var hidesFlagged: Bool {
        _ = revision
        guard !showsDeferred, let store else { return false }
        return !((try? store.tasks(filter: .flagged(unavailable: true))) ?? []).isEmpty
    }

    /// To-do tasks with no tags, the Inbox's included.
    var untagged: [TaskItem] {
        _ = revision
        guard let store else { return [] }
        // Only a tag makes a task unavailable, so none of these is.
        let open = (try? store.tasks(filter: .open(unavailable: true))) ?? []
        return TagOutline.untagged(inbox + shown(open))
    }

    /// Where a task can go, for the place picker. `current` is kept even
    /// when its project is resolved.
    func locations(current: Location?) -> Locations {
        Locations(
            folders: folders, projects: Array(projectsById.values),
            inbox: String(localized: "Inbox"), noProject: String(localized: "No Project"), current: current)
    }

    /// Tags matching a typed query, best first; none for a blank one.
    func searchTags(_ query: String) -> [TagItem] {
        _ = revision
        guard let store else { return [] }
        // The engine compares text as stored: in NFC.
        let query = query.precomposedStringWithCanonicalMapping
        return (try? store.searchTags(query: query, limit: 50)) ?? []
    }

    /// Reads the lists again.
    func reload() {
        guard let store else { return }
        do {
            inbox = shown(try store.tasks(filter: .inbox))
            agenda = try Agenda.today(store)
            let all = try store.projects()
            projects = all.filter { $0.state == .toDo }
            projectsById = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
            folders = try store.folders()
            outline = ProjectOutline(folders: folders, projects: all, showsDeferred: showsDeferred)
            tagOutline = TagOutline(tags: try store.tags())
            preferences = try store.preferences()
            let status = try store.status()
            lastSyncedAt = status.lastSyncedAt
            pending = status.pending
            revision += 1
        } catch StoreError.Closed {
        } catch {
            problem = .database
        }
    }
}

/// Something to tell the user.
enum Problem: Identifiable, Equatable {
    case badAddress
    case unreachable
    case signInFailed(String)
    case signedOut
    case otherAccount
    case database
    case server(Int)
    case outdated(String)
    case invalid(String)

    var id: String { "\(self)" }

    init(_ error: ServerError) {
        switch error {
        case .network: self = .unreachable
        case .badAddress: self = .badAddress
        case .oauth(let code): self = .signInFailed(code)
        case .notSignedIn: self = .signedOut
        case .forbidden: self = .server(403)
        case .gone: self = .server(410)
        case .clientOutdated(let minimum): self = .outdated(minimum)
        case .status(let status): self = .server(status)
        }
    }

    var title: String {
        switch self {
        case .badAddress: String(localized: "That is not a server address")
        case .unreachable: String(localized: "The server could not be reached")
        case .signInFailed: String(localized: "Sign-in did not finish")
        case .signedOut: String(localized: "You were signed out")
        case .otherAccount: String(localized: "This data belongs to another account")
        case .database: String(localized: "The local data could not be read")
        case .server: String(localized: "The server could not sync")
        case .outdated: String(localized: "Update Marskal to keep syncing")
        case .invalid: String(localized: "That change could not be made")
        }
    }

    var message: String {
        switch self {
        case .badAddress:
            String(localized: "Type the address you open Marskal at in a browser, such as marskal.example.")
        case .unreachable:
            String(localized: "Check the address and your connection. Your changes are kept and sent later.")
        case .signInFailed(let code):
            String(localized: "The server answered “\(code)”. Try signing in again.")
        case .signedOut:
            String(localized: "This device was signed out on the server. Sign in again to keep syncing.")
        case .otherAccount:
            String(localized: "It has changes that were not sent yet. Sign out to remove them from this device, then sign in again.")
        case .database:
            String(localized: "Try closing and opening the app again.")
        case .server(let status):
            String(localized: "The server answered with status \(status). Your changes are kept and sent later.")
        case .outdated(let minimum):
            String(localized: "This server needs Marskal \(minimum) or later. Your changes are kept and sent after the update.")
        case .invalid(let reason):
            // The engine's reason, in English, as the server would give it.
            reason
        }
    }
}
