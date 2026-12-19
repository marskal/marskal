import MarskalKit
import SwiftUI

/// One project: its title, notes, URL, flag, dates, and folder to edit, and
/// Done, Drop, and Reopen. A text field saves when it loses focus, so
/// typing is one change rather than one per key.
struct ProjectDetailView: View {
    let projectId: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var title = ""
    @State private var url = ""
    @State private var editingDate: DateField?
    @State private var choosingFolder = false
    @FocusState private var focus: Field?

    private enum Field { case title, url }

    var body: some View {
        let project = model.projectsById[projectId]
        Group {
            if let project {
                form(project)
            } else {
                ContentUnavailableView("This project was deleted", systemImage: ProjectsView.projectSymbol)
            }
        }
        .navigationTitle("Project")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { load(project) }
        // A sync or another view changed it: show that, but not over what
        // is being typed.
        .onChange(of: project) { _, new in load(new) }
        .onChange(of: focus) { old, _ in
            if let old { save(old) }
        }
        // Before the app closes the database in the background.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { saveAll() }
        }
        .onDisappear { saveAll() }
        .sheet(item: $editingDate) { field in
            if let project {
                DateSheet(field: field, stored: DateValue(project.dates, field)) {
                    model.edit(project, [DateValue.projectChange(field, to: $0)])
                }
            }
        }
        .sheet(isPresented: $choosingFolder) {
            if let project {
                FolderSheet(current: project.folderId) { model.edit(project, [.folder(folderId: $0)]) }
            }
        }
    }

    private func form(_ project: ProjectItem) -> some View {
        Form {
            Section {
                // A title is one line; it wraps when long. Return ends it.
                TextField("Title", text: $title, axis: .vertical)
                    .font(.title3)
                    .focused($focus, equals: .title)
                    .submitLabel(.done)
                    .onChange(of: title) { _, new in
                        if new.contains(where: \.isNewline) {
                            title = new.filter { !$0.isNewline }
                            focus = nil
                        }
                    }
                NavigationLink {
                    NotesEditor { model.projectsById[projectId]?.notes } save: { notes in
                        if let project = model.projectsById[projectId], notes != project.notes {
                            model.edit(project, [.notes(notes: notes)])
                        }
                    }
                } label: {
                    NotesPreview(notes: project.notes)
                }
            }

            Section {
                HStack {
                    TextField("URL", text: $url)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($focus, equals: .url)
                    if let link {
                        Button("Open Link", systemImage: "arrow.up.right.square") { openURL(link) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
                Toggle(isOn: flagged(project)) {
                    Label("Flagged", systemImage: "flag")
                }
            } footer: {
                if !urlIsAcceptable {
                    Text("A URL must be absolute, such as https://marskal.example.")
                        .foregroundStyle(.red)
                } else if project.flagged {
                    Text("Its tasks are flagged too.")
                }
            }

            DatesSection(project: project) { editingDate = $0 }

            Section {
                Button { choosingFolder = true } label: {
                    LabeledContent("Folder") {
                        FolderName(id: project.folderId)
                    }
                }
                .foregroundStyle(.primary)
            }

            Section {
                if project.state == .toDo {
                    Button("Mark Done", systemImage: "checkmark.circle") { model.setState(project, .done) }
                    Button("Drop", systemImage: "xmark.circle") { model.setState(project, .dropped) }
                } else {
                    Text(project.state == .done ? "Done" : "Dropped")
                    Button("Reopen", systemImage: "arrow.uturn.backward.circle") { model.setState(project, .toDo) }
                }
            } footer: {
                if project.state == .toDo {
                    Text("Marking a project Done or dropping it resolves its tasks too.")
                }
            }
        }
    }

    private func flagged(_ project: ProjectItem) -> Binding<Bool> {
        Binding(
            get: { project.flagged },
            set: { model.edit(project, [.flagged(flagged: $0)]) })
    }

    private var trimmedURL: String {
        url.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var urlIsAcceptable: Bool {
        trimmedURL.isEmpty || urlIsValid(url: trimmedURL)
    }

    /// The URL in the field, when it is one to open.
    private var link: URL? {
        guard !trimmedURL.isEmpty, urlIsValid(url: trimmedURL) else { return nil }
        return URL(string: trimmedURL)
    }

    // MARK: Saving

    private func load(_ project: ProjectItem?) {
        guard let project else { return }
        if focus != .title { title = project.title }
        if focus != .url { url = project.url ?? "" }
    }

    private func saveAll() {
        save(.title)
        save(.url)
    }

    private func save(_ field: Field) {
        guard let project = model.projectsById[projectId] else { return }
        switch field {
        case .title:
            guard title != project.title else { return }
            let new = title.trimmingCharacters(in: .whitespacesAndNewlines)
            // A project always has a title: a blank one puts the old one back.
            if new.isEmpty {
                title = project.title
            } else if new != project.title {
                model.edit(project, [.title(title: new)])
            }
        case .url:
            guard url != (project.url ?? "") else { return }
            // A bad URL stays in the field, with the footer saying why.
            guard urlIsAcceptable else { return }
            let new = trimmedURL.isEmpty ? nil : trimmedURL
            if new != project.url { model.edit(project, [.url(url: new)]) }
        }
    }
}

/// Creates projects: a title and a folder. Return adds the project and
/// clears the title for the next; Add adds it and closes.
struct NewProjectSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var folderId: UUID?
    @State private var flagged = false
    @State private var added = 0
    @State private var choosingFolder = false
    @FocusState private var focused: Bool

    /// A new project in `folder`, or at the top for `nil`.
    init(folder: UUID?) {
        _folderId = State(initialValue: folder)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title)
                        .focused($focused)
                        .submitLabel(.next)
                        .onSubmit {
                            add()
                            focused = true
                        }
                } footer: {
                    if added > 0 { Text("\(added) projects added") }
                }

                Section {
                    Button { choosingFolder = true } label: {
                        LabeledContent("Folder") {
                            FolderName(id: folderId)
                        }
                    }
                    .foregroundStyle(.primary)
                    Toggle(isOn: $flagged) {
                        Label("Flagged", systemImage: "flag")
                    }
                }
            }
            .navigationTitle("Add Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", role: .close) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", role: .confirm) {
                        add()
                        dismiss()
                    }
                    .disabled(trimmed.isEmpty)
                }
            }
            .onAppear { focused = true }
            .sheet(isPresented: $choosingFolder) {
                FolderSheet(current: folderId) { folderId = $0 }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var trimmed: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func add() {
        guard !trimmed.isEmpty else { return }
        model.addProject(NewProject(title: trimmed, flagged: flagged, folderId: folderId))
        title = ""
        added += 1
    }
}

/// A folder's name, or No Folder.
struct FolderName: View {
    let id: UUID?
    @Environment(AppModel.self) private var model

    var body: some View {
        if let id, let folder = model.folders.first(where: { $0.id == id }) {
            // A folder's name is the user's own text, not translated.
            Text(verbatim: folder.name)
        } else {
            Text("No Folder")
        }
    }
}

/// Picks the folder a project is filed in, or none: the active folders as
/// an outline (ADR 0009). The current one is offered even when dropped.
struct FolderSheet: View {
    let current: UUID?
    let choose: (UUID?) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                choice(nil, depth: 0) {
                    Label("No Folder", systemImage: ProjectsView.noProjectSymbol)
                }
                ForEach(rows, id: \.folder.id) { row in
                    choice(row.folder.id, depth: row.depth) {
                        // A folder's name is the user's own text, not translated.
                        Label(row.folder.name, systemImage: ProjectsView.folderSymbol)
                    }
                }
            }
            .navigationTitle("Folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
            }
        }
    }

    /// Active folders, each before the folders inside it, by rank; then the
    /// current one if it is not among them.
    private var rows: [(folder: FolderItem, depth: Int)] {
        var rows: [(folder: FolderItem, depth: Int)] = []
        func walk(_ parent: UUID?, _ depth: Int) {
            for case .folder(let folder) in model.outline.children(of: parent) {
                rows.append((folder, depth))
                walk(folder.id, depth + 1)
            }
        }
        walk(nil, 0)
        if let current, !rows.contains(where: { $0.folder.id == current }),
            let folder = model.folders.first(where: { $0.id == current })
        {
            rows.append((folder, 0))
        }
        return rows
    }

    private func choice(_ id: UUID?, depth: Int, @ViewBuilder label: () -> some View) -> some View {
        Button {
            if id != current { choose(id) }
            dismiss()
        } label: {
            HStack {
                label()
                    .padding(.leading, CGFloat(depth) * 16)
                Spacer(minLength: 0)
                if id == current {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .accessibilityLabel(Text("Current"))
                }
            }
        }
        .foregroundStyle(.primary)
    }
}

extension View {
    /// Done and Flag on a leading swipe, Drop on a trailing one, and all of
    /// them with Details in the context menu, which calls `details`.
    func projectActions(_ project: ProjectItem, details: @escaping () -> Void) -> some View {
        modifier(ProjectActions(project: project, details: details))
    }
}

private struct ProjectActions: ViewModifier {
    let project: ProjectItem
    let details: () -> Void
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .leading) {
                done.tint(.green)
                flag.tint(.orange)
            }
            .swipeActions(edge: .trailing) {
                drop.tint(.gray)
            }
            .contextMenu {
                done
                drop
                flag
                Button("Details", systemImage: "info.circle", action: details)
            }
    }

    private var done: some View {
        Button("Done", systemImage: "checkmark") { model.setState(project, .done) }
    }

    private var drop: some View {
        Button("Drop", systemImage: "xmark") { model.setState(project, .dropped) }
    }

    @ViewBuilder
    private var flag: some View {
        if project.flagged {
            Button("Unflag", systemImage: "flag.slash") { model.edit(project, [.flagged(flagged: false)]) }
        } else {
            Button("Flag", systemImage: "flag") { model.edit(project, [.flagged(flagged: true)]) }
        }
    }
}
