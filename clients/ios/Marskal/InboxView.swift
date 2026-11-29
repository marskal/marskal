import MarskalKit
import SwiftUI

/// The Inbox, read from the local database. Capture with the add button;
/// check a task off with its circle or a swipe, or move it out.
struct InboxView: View {
    @Environment(AppModel.self) private var model
    @State private var capturing = false
    @State private var moving: TaskItem?
    @State private var addingSubtask: TaskItem?
    @State private var confirmingSignOut = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(TaskOutline(tasks: model.inbox, collapsed: model.collapsed).rows) { row($0) }
                } footer: {
                    SyncStatus()
                }
            }
            .animation(.default, value: model.inbox.map(\.id))
            .overlay {
                if model.inbox.isEmpty && !model.syncing {
                    if model.hidesDeferred(at: .inbox) {
                        DeferredHidden()
                    } else {
                        ContentUnavailableView("The Inbox is empty", systemImage: "tray")
                    }
                }
            }
            .refreshable { await model.refresh() }
            .navigationTitle("Inbox")
            .taskDestination()
            .showDeferredToggle()
            .toolbar {
                // Not the bottom bar: the tab bar covers it.
                ToolbarItem(placement: .primaryAction) {
                    Button("Add to Inbox", systemImage: "plus") { capturing = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            confirmingSignOut = true
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                }
            }
            .sheet(isPresented: $capturing) {
                CaptureSheet(place: .inbox)
            }
            .sheet(item: $moving) { task in
                MoveSheet(task: task)
            }
            .sheet(item: $addingSubtask) { task in
                CaptureSheet(under: task)
            }
            .confirmationDialog("Sign out?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive) {
                    Task { await model.signOut() }
                }
            } message: {
                if model.pending > 0 {
                    Text("\(model.pending) changes on this device have not reached the server, and will be lost.")
                } else {
                    Text("The tasks on this device are removed. They stay on the server.")
                }
            }
        }
    }

    private func row(_ row: TaskOutline.Row) -> some View {
        NavigationLink(value: TaskRoute(id: row.task.id)) {
            TaskRow(task: row.task, outline: row) { model.setState(row.task, .done) }
        }
        .taskActions(row.task, moving: $moving, addingSubtask: $addingSubtask, outline: row)
    }
}

extension TaskItem: @retroactive Identifiable {}

extension View {
    /// Done on a leading swipe; Drop and Move on a trailing one and in the
    /// context menu. Move sets `moving`, for the view to show a MoveSheet.
    /// Given `addingSubtask`, the context menu also has Add Subtask, which
    /// sets it for the view to show a CaptureSheet. Given the task's row in
    /// an outline, both have Indent and Outdent where it can go.
    func taskActions(
        _ task: TaskItem, moving: Binding<TaskItem?>, addingSubtask: Binding<TaskItem?>? = nil,
        outline: TaskOutline.Row? = nil
    ) -> some View {
        modifier(TaskActions(task: task, moving: moving, addingSubtask: addingSubtask, outline: outline))
    }
}

private struct TaskActions: ViewModifier {
    let task: TaskItem
    @Binding var moving: TaskItem?
    let addingSubtask: Binding<TaskItem?>?
    let outline: TaskOutline.Row?
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .leading) {
                Button("Done", systemImage: "checkmark") { model.setState(task, .done) }
                    .tint(.green)
                // Not full-swipe: Done comes first.
                if outline?.canIndent == true { indent.tint(.blue) }
                if outline?.canOutdent == true { outdent.tint(.teal) }
            }
            .swipeActions(edge: .trailing) {
                Button("Drop", systemImage: "xmark") { model.setState(task, .dropped) }
                    .tint(.gray)
                Button("Move", systemImage: "folder") { moving = task }
                    .tint(.indigo)
            }
            .contextMenu {
                Button("Done", systemImage: "checkmark") { model.setState(task, .done) }
                Button("Drop", systemImage: "xmark") { model.setState(task, .dropped) }
                Button("Move…", systemImage: "folder") { moving = task }
                if let addingSubtask {
                    Button("Add Subtask…", systemImage: "plus") { addingSubtask.wrappedValue = task }
                }
                if outline?.canIndent == true { indent }
                if outline?.canOutdent == true { outdent }
            }
    }

    private var indent: some View {
        Button("Indent", systemImage: "increase.indent") { model.indent(task) }
    }

    private var outdent: some View {
        Button("Outdent", systemImage: "decrease.indent") { model.outdent(task) }
    }
}

/// A task in a list: a circle that marks it Done, its title, project, and
/// flag, and whatever the list shows after them.
struct TaskRow<Detail: View>: View {
    let task: TaskItem
    /// By its depth in the outline.
    var indented = true
    /// Its project under the title; off where the list is that project.
    var showsProject = true
    /// Its dates under the title; off where the list shows its time.
    var showsDates = true
    /// "Inbox" under the title of a task in the Inbox, where the list mixes
    /// places.
    var marksInbox = false
    /// Its row in an outline, for a button that shows or hides its subtasks.
    var outline: TaskOutline.Row?
    let complete: () -> Void
    @ViewBuilder var detail: Detail

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let outline { Disclosure(row: outline) }

            Button(action: complete) {
                Image(systemName: "circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Mark “\(task.title)” Done"))

            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                let project = showsProject ? task.project : nil
                let inInbox = marksInbox && task.inbox
                if project != nil || inInbox || (showsDates && RowDates.any(task)) {
                    HStack(spacing: 10) {
                        if let project {
                            Text(project)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else if inInbox {
                            Text("Inbox")
                                .foregroundStyle(.secondary)
                        }
                        if showsDates {
                            RowDates(task: task)
                        }
                    }
                    .font(.footnote)
                }
            }

            Spacer(minLength: 0)

            if task.flagged {
                Image(systemName: "flag.fill")
                    .foregroundStyle(.orange)
                    .accessibilityLabel(Text("Flagged"))
            }

            detail
        }
        .padding(.leading, indented ? CGFloat(task.depth) * 16 : 0)
    }
}

extension TaskRow where Detail == EmptyView {
    init(
        task: TaskItem, indented: Bool = true, showsProject: Bool = true, showsDates: Bool = true,
        marksInbox: Bool = false, outline: TaskOutline.Row? = nil, complete: @escaping () -> Void
    ) {
        self.init(
            task: task, indented: indented, showsProject: showsProject, showsDates: showsDates,
            marksInbox: marksInbox, outline: outline, complete: complete
        ) { EmptyView() }
    }
}

/// Shows or hides a task's subtasks, as a chevron before it. In a list
/// with subtasks, rows without them keep the space, so siblings line up.
private struct Disclosure: View {
    let row: TaskOutline.Row
    @Environment(AppModel.self) private var model

    var body: some View {
        if row.hasSubtasks {
            Button {
                withAnimation { model.toggleCollapsed(row.task) }
            } label: {
                Image(systemName: "chevron.right")
                    .rotationEffect(row.collapsed ? .zero : .degrees(90))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(row.collapsed ? Text("Show Subtasks") : Text("Hide Subtasks"))
        } else if row.besideSubtasks {
            Color.clear.frame(width: 16, height: 1)
                .accessibilityHidden(true)
        }
    }
}

/// Moves a task to another place.
struct MoveSheet: View {
    let task: TaskItem
    @Environment(AppModel.self) private var model

    var body: some View {
        PlaceSheet(title: "Move To", current: task.location) { location in
            if location != task.location { model.move(task, to: location) }
        }
    }
}

extension TaskItem {
    /// The Inbox, No project, or its project (ADR 0017).
    var location: Location {
        if inbox { return .inbox }
        if let projectId { return .project(id: projectId) }
        return .noProject
    }
}

/// Picks where a task goes, as the web's location picker does (ADR 0017,
/// ADR 0033): the Inbox, No project, and every open project with the
/// folders it is in. Typing narrows them by name or folder path. A project
/// the sidebar hides is dimmed and comes last. The current place has a
/// checkmark.
struct PlaceSheet: View {
    let title: LocalizedStringKey
    let current: Location
    let choose: (Location) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            let found = model.locations(current: current).search(query)
            List(found) { target in
                Button {
                    choose(target.location)
                    dismiss()
                } label: {
                    HStack {
                        Label {
                            path(target)
                        } icon: {
                            Image(systemName: symbol(target.location))
                        }
                        Spacer(minLength: 0)
                        if target.location == current {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                                .accessibilityLabel(Text("Current"))
                        }
                    }
                }
                .foregroundStyle(.primary)
            }
            .overlay {
                if found.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
            }
        }
    }

    // Folders in gray, then the name, gray too when the sidebar hides it.
    // A folder's or project's name is the user's own text, not translated.
    private func path(_ target: Locations.Target) -> Text {
        var text = AttributedString()
        for folder in target.path.dropLast() {
            var segment = AttributedString("\(folder) › ")
            segment.foregroundColor = .secondary
            text += segment
        }
        var name = AttributedString(target.path.last ?? "")
        if target.hidden { name.foregroundColor = .secondary }
        text += name
        return Text(text)
    }

    private func symbol(_ location: Location) -> String {
        switch location {
        case .inbox: ProjectsView.inboxSymbol
        case .noProject: ProjectsView.noProjectSymbol
        case .project: ProjectsView.projectSymbol
        }
    }
}

/// How the last sync went, below a page's list: the bottom bar would put
/// it behind the tab bar.
struct SyncStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.syncing {
            Text("Syncing…")
        } else if model.offline {
            if model.pending > 0 {
                Text("Offline, \(model.pending) changes waiting")
            } else {
                Text("Offline")
            }
        } else if let at = model.lastSyncedAt {
            // Redrawn each minute from the sync, as the wording changes.
            TimelineView(.periodic(from: at, by: 60)) { context in
                if context.date.timeIntervalSince(at) < 60 {
                    Text("Synced just now")
                } else {
                    // Whole minutes or more, so never in seconds.
                    Text("Synced \(at, format: .relative(presentation: .named))")
                }
            }
        } else {
            Text("Not synced yet")
        }
    }
}
