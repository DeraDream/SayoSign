import SwiftUI

struct TabPreferencesView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    private let all = [0, 1, 2, 4, 3]

    private func title(_ id: Int) -> String {
        switch id {
        case 0: return L("Library")
        case 1: return L("Plugin library")
        case 2: return L("Sources")
        case 4: return L("Downloads")
        default: return L("Settings")
        }
    }

    var body: some View {
        NavigationView {
            List {
                Section(header: Text(L("Visible tabs")), footer: Text(L("Drag to reorder. Settings is always available."))) {
                    ForEach(state.settings.visibleTabs, id: \.self) { id in
                        HStack {
                            Text(title(id)); Spacer()
                            if id != 3 {
                                Button { state.settings.tabOrder = state.settings.visibleTabs.filter { $0 != id } } label: {
                                    Image(systemName: "minus.circle.fill").foregroundColor(.red)
                                }.accessibilityLabel(L("Hide") + " " + title(id))
                                    .accessibilityIdentifier("tabs.hide.\(id)")
                            } else { Image(systemName: "lock.fill").foregroundColor(.secondary) }
                        }
                    }.onMove { offsets, destination in
                        var tabs = state.settings.visibleTabs
                        tabs.move(fromOffsets: offsets, toOffset: destination)
                        state.settings.tabOrder = tabs
                    }
                }
                let hidden = all.filter { !state.settings.visibleTabs.contains($0) }
                if !hidden.isEmpty {
                    Section(header: Text(L("Hidden tabs"))) {
                        ForEach(hidden, id: \.self) { id in
                            Button {
                                var tabs = state.settings.visibleTabs
                                tabs.insert(id, at: max(0, tabs.count - 1))
                                state.settings.tabOrder = tabs
                            } label: { Label(title(id), systemImage: "plus.circle") }
                                .accessibilityIdentifier("tabs.show.\(id)")
                        }
                    }
                }
                Button(L("Restore defaults")) { state.settings.tabOrder = nil }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(L("Tab bar layout"))
            .navigationBarItems(trailing: Button(L("Done")) { dismiss() })
        }.navigationViewStyle(.stack)
    }
}
