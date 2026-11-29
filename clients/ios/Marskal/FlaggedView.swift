import MarskalKit
import SwiftUI

/// Open tasks flagged by themselves or by their project, the Inbox's
/// included (ADR 0025). A flat list, as on the web: a parent task does not
/// flag its subtasks.
struct FlaggedView: View {
    static let flagSymbol = "flag"
    @Environment(AppModel.self) private var model
    @State private var moving: TaskItem?

    var body: some View {
        NavigationStack {
            let tasks = model.flagged
            List {
                Section {
                    ForEach(tasks) { task in
                        NavigationLink(value: TaskRoute(id: task.id)) {
                            TaskRow(task: task, indented: false, marksInbox: true) { model.setState(task, .done) }
                        }
                        .taskActions(task, moving: $moving)
                    }
                } footer: {
                    SyncStatus()
                }
            }
            .animation(.default, value: tasks.map(\.id))
            .overlay {
                if tasks.isEmpty && !model.syncing {
                    if model.hidesFlagged {
                        ContentUnavailableView {
                            Label("All deferred", systemImage: DateField.defer.symbol)
                        } description: {
                            Text("The flagged tasks still to do are deferred or unavailable.")
                        } actions: {
                            Button("Show Deferred") { model.showsDeferred = true }
                        }
                    } else {
                        ContentUnavailableView(
                            "Nothing flagged",
                            systemImage: FlaggedView.flagSymbol,
                            description: Text("Flag a task, or its project, to keep it here."))
                    }
                }
            }
            .refreshable { await model.refresh() }
            .navigationTitle("Flagged")
            .showDeferredToggle()
            .taskDestination()
            .sheet(item: $moving) { task in
                MoveSheet(task: task)
            }
        }
    }
}
