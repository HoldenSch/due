import SwiftUI
import DueCore

/// Create or change a category without going to Settings: name, what belongs in it (sent to the model), color, and whether it catches everything else.
struct CategoryEditor: View {
    let target: CategoryEditTarget
    @Environment(AppModel.self) private var m
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var hint = ""
    @State private var color = 0
    @State private var catchAll = false
    @State private var confirmDelete = false
    @FocusState private var nameFocused: Bool

    private var original: String? { if case .edit(let n) = target { return n }; return nil }
    private var clash: Bool {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        return !n.isEmpty && m.categorySpecs.contains { $0.name.lowercased() == n && $0.name != original }
    }
    private var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && !clash }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name).focused($nameFocused).onSubmit { if canSave { save() } }
                    if clash { Text("You already have a category with that name.").font(.footnote).foregroundStyle(Theme.hot) }
                    TextField("What goes here, in your words", text: $hint, axis: .vertical).lineLimit(1...3)
                } footer: {
                    Text("The name and description go to the model with every item, so Due files things the way you do.")
                }
                Section("Color") {
                    HStack(spacing: 12) {
                        ForEach(0..<Theme.palette.count, id: \.self) { i in
                            Button { withAnimation(Motion.pop) { color = i } } label: {
                                Circle().fill(Theme.color(slot: i)).frame(width: 24, height: 24)
                                    .overlay(Circle().stroke(Theme.ink, lineWidth: color == i ? 2.5 : 0).padding(-3))
                            }.buttonStyle(.plain).accessibilityLabel("Color \(i + 1)")
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    Toggle("Everything else goes here", isOn: $catchAll)
                } footer: {
                    Text("Items that fit no other category are filed in the one marked this way.")
                }
                if original != nil, m.categorySpecs.count > 1 {
                    Section { Button("Delete category…", role: .destructive) { confirmDelete = true } }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(original == nil ? "New category" : "Edit category")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(original == nil ? "Add" : "Save") { save() }.disabled(!canSave) }
            }
            .confirmationDialog("Delete \"\(original ?? "")\"? Its items move to \"\(m.fallbackCategory == original ? (m.categorySpecs.first { $0.name != original }?.name ?? "") : m.fallbackCategory)\".", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { if let o = original { Task { await m.deleteCategory(o); dismiss() } } }
            }
        }
        .onAppear {
            switch target {
            case .new:
                let used = Set(m.categorySpecs.map(\.colorIndex))
                color = (0..<Theme.palette.count).first { !used.contains($0) } ?? m.categorySpecs.count % Theme.palette.count
                nameFocused = true
            case .edit(let n):
                if let s = m.categorySpecs.first(where: { $0.name == n }) { name = s.name; hint = s.hint; color = s.colorIndex; catchAll = m.fallbackCategory == n }
            }
        }
        #if os(macOS)
        .frame(width: 400, height: 470)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private func save() {
        guard canSave else { return }
        if let o = original { Task { await m.updateCategory(o, name: name, hint: hint, color: color, catchAll: catchAll); dismiss() } }
        else { m.createCategory(name: name, hint: hint, color: color, catchAll: catchAll); dismiss() }
    }
}
