import SwiftUI

/// The parts on this iPad.
struct HomeView: View {
    private let library = PartLibrary()
    @State private var items: [PartLibrary.Item] = []
    @State private var open: URL?
    @State private var doomed: PartLibrary.Item?
    @State private var failure: String?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let url = open {
                EditorView(model: EditorModel(url: url)) { open = nil; refresh() }.id(url)
            } else {
                list
            }
        }
        .task {
            refresh()
            #if DEBUG
            if let demo = Demo.requested { open = try? demo.write(to: library) }
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            // The Files app may have changed the folder.
            if phase == .active, open == nil { refresh() }
        }
    }

    private var list: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 16)], spacing: 16) {
                    Button(action: create) {
                        Label("New part", systemImage: "plus")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 96)
                    }
                    .buttonStyle(.borderedProminent)
                    ForEach(items) { item in
                        Button { open = item.url } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Label(item.name, systemImage: "cube").font(.headline).lineLimit(1)
                                Text(item.modified, format: .dateTime.day().month().hour().minute())
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                        }
                        .buttonStyle(.bordered)
                        .contextMenu {
                            ShareLink("Share", item: item.url)
                            Button("Delete", systemImage: "trash", role: .destructive) { doomed = item }
                        }
                    }
                }
                .padding(24)
                if items.isEmpty {
                    Text("Your parts will appear here. They stay on this iPad and work offline.")
                        .foregroundStyle(.secondary).padding(.horizontal, 24)
                }
            }
            .navigationTitle(Text(verbatim: "AtlasCAD"))
        }
        .alert("Delete this part?", isPresented: Binding(present: $doomed), presenting: doomed) { item in
            Button("Delete", role: .destructive) { attempt { try library.delete(item.url) } }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("“\(item.name)” will be removed from this iPad. This cannot be undone.")
        }
        .alert("Something went wrong", isPresented: Binding(present: $failure), presenting: failure) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text(verbatim: $0) }
    }

    private func refresh() { items = library.items() }

    private func create() {
        attempt { open = try library.create(named: String(localized: "Part")) }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { failure = error.localizedDescription }
        refresh()
    }
}

extension Binding where Value == Bool {
    /// True while there is a value. Setting it to false clears the value.
    init<Wrapped>(present value: Binding<Wrapped?>) {
        self.init(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}
