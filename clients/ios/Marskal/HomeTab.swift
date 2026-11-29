import MarskalKit
import SwiftUI

/// The views that are not a project or a tag: the Inbox, Today, and
/// Flagged, with how many tasks each has. The app opens the one the user's
/// home view preference names (ADR 0023) at launch, and again after a while
/// away, with this list one step back. The account comes last: Sign Out, and
/// the server signed in to.
struct HomeTab: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingSignOut = false

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.homePath) {
            List {
                Section {
                    ForEach(HomeRoute.allCases, id: \.self) { route in
                        NavigationLink(value: route) {
                            LabeledContent {
                                Text(count(route), format: .number)
                            } label: {
                                Label(route.title, systemImage: route.symbol)
                            }
                        }
                    }
                } footer: {
                    SyncStatus()
                }
                Section {
                    Button(role: .destructive) {
                        confirmingSignOut = true
                    } label: {
                        // Red icon too: a list tints it, not the role.
                        Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                            .foregroundStyle(.red)
                    }
                } footer: {
                    // A footer, not a row, so it does not look like something to tap.
                    if let server = model.session?.server {
                        Text("Signed in to \(server.host() ?? server.absoluteString)")
                    }
                }
            }
            .refreshable { await model.refresh() }
            .navigationTitle("Home")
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
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case .inbox: InboxView()
                case .agenda: AgendaView()
                case .flagged: FlaggedView()
                }
            }
            .taskDestination()
        }
    }

    private func count(_ route: HomeRoute) -> Int {
        switch route {
        case .inbox: model.inbox.count
        case .agenda: model.agenda.count
        case .flagged: model.flagged.count
        }
    }
}

/// A view on the Home tab.
enum HomeRoute: Hashable, CaseIterable {
    case inbox
    case agenda
    case flagged

    var title: LocalizedStringKey {
        switch self {
        case .inbox: "Inbox"
        case .agenda: "Today"
        case .flagged: "Flagged"
        }
    }

    var symbol: String {
        switch self {
        case .inbox: ProjectsView.inboxSymbol
        case .agenda: "calendar"
        case .flagged: FlaggedView.flagSymbol
        }
    }
}

/// A tab in the tab bar.
enum AppTab: Hashable {
    case home
    case projects
    case tags
}
