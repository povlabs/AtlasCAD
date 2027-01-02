import SwiftUI

/// The part as a tree. A plane or an unused sketch is selected, a feature or its
/// sketch is edited. An import has nothing to edit, so its row only offers to
/// delete it.
struct FeatureManager: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(spacing: 0) {
            if let choice = model.choice {
                HStack(spacing: 8) {
                    Text(verbatim: choice.prompt).font(.subheadline)
                    Spacer(minLength: 0)
                    Button("Cancel") { model.cancelPlaneChoice() }.buttonStyle(CommandStyle())
                }
                .padding(.horizontal, 12)
                .background(Color.chosen)
                Divider()
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(model.document.tree, id: \.self) { row($0) }
                }
                .padding(.vertical, 6)
            }
        }
    }

    @ViewBuilder private func row(_ item: TreeItem) -> some View {
        switch item {
        case .part:
            label(model.name, indent: 0) { Image(systemName: "cube").foregroundStyle(Color.brand) }
                .fontWeight(.semibold)
        case .plane(let plane):
            button(isLit: model.selectedPlane == plane, action: { model.selectPlane(plane) }) {
                label(name(plane), indent: 1) {
                    PlaneIcon().stroke(Color.brand, lineWidth: 1.5).frame(width: 20, height: 20)
                }
            }
        case .feature(let id):
            if let solid = model.document.feature(id)?.imported {
                importRow(id, solid)
            } else {
                featureRow(id)
            }
        case .sketch(let id):
            button(action: { model.editSketch(of: id) }) { sketchLabel(id, indent: 2) }
        case .unusedSketch(let id):
            unusedSketchRow(id)
        }
    }

    private func sketchLabel(_ id: UInt32, indent: Int) -> some View {
        label(model.document.sketchName(id), indent: indent) {
            Image(systemName: "pencil.and.outline").foregroundStyle(Color.brand)
        }
    }

    /// What can be done with the sketch appears under its row once it is selected.
    @ViewBuilder private func unusedSketchRow(_ id: UInt32) -> some View {
        let isSelected = model.selectedSketch == id
        button(isLit: isSelected, action: { model.selectSketch(id) }) { sketchLabel(id, indent: 1) }
        if isSelected {
            HStack(spacing: 8) {
                Button("Edit Sketch") { model.editSketch(of: id) }
                Button("Delete", role: .destructive) { model.deleteSketch(id) }
            }
            .buttonStyle(CommandStyle(isFramed: true, fillsWidth: true))
            .disabled(!model.isIdle)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
    }

    private func featureRow(_ id: UInt32) -> some View {
        button(action: { model.editFeature(id) }) {
            label(model.document.featureName(id) ?? "", indent: 1) {
                Image(systemName: model.document.feature(id)?.operation == .cut ? "cube.transparent" : "cube.fill")
                    .foregroundStyle(Color.solid)
            }
        }
    }

    private func importRow(_ id: UInt32, _ solid: ImportedSolid) -> some View {
        HStack(spacing: 0) {
            label(model.document.featureName(id) ?? "", detail: solid.fileName, indent: 1) {
                Image(systemName: "square.and.arrow.down").foregroundStyle(Color.solid)
            }
            .padding(.leading, 6)  // as inside a button
            .accessibilityElement(children: .combine)
            Button(role: .destructive) { model.deleteFeature(id) } label: {
                Label("Delete", systemImage: "trash").labelStyle(.iconOnly)
            }
            .buttonStyle(CommandStyle())
            .disabled(!model.isIdle)
        }
    }

    private func button(isLit: Bool = false, action: @escaping () -> Void,
                        @ViewBuilder label: () -> some View) -> some View {
        Button(action: action, label: label)
            .buttonStyle(CommandStyle(isLit: isLit, fillsWidth: true))
            .accessibilityAddTraits(isLit ? .isSelected : [])
            .disabled(!model.isIdle)
    }

    private func label(_ name: String, detail: String? = nil, indent: Int,
                       @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 10) {
            icon().frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).foregroundStyle(Color.primary)
                if let detail {
                    Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).truncationMode(.middle)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(6 + 20 * indent))
        .frame(minHeight: 44)
    }

    private func name(_ plane: SketchPlane) -> String {
        switch plane {
        case .xz: return String(localized: "Front Plane")
        case .xy: return String(localized: "Top Plane")
        case .yz: return String(localized: "Right Plane")
        case .face: return ""  // never a row of the tree
        }
    }
}
