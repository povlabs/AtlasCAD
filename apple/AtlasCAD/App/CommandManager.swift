import SwiftUI
import UniformTypeIdentifiers

/// The tabs, and under them the commands of the open tab.
struct CommandManager: View {
    @ObservedObject var model: EditorModel
    @State private var isImporting = false
    /// Extensions match in any letter case.
    private static let stepTypes = ["step", "stp"].compactMap { UTType(filenameExtension: $0) }

    var body: some View {
        VStack(spacing: 0) {
            tabs
            if model.showsCommands {
                Divider()
                // Scrolls where the row is wider than the screen, as in portrait.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) { commands }.padding(.horizontal, 6)
                }
                .frame(height: 72)
            }
        }
        .background(Color.panel)
        .fileImporter(isPresented: $isImporting, allowedContentTypes: Self.stepTypes) { result in
            switch result {
            case .success(let url): model.importSTEP(from: url)
            case .failure(let error): model.notice = .init(text: error.localizedDescription, kind: .problem)
            }
        }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            Button { model.showsTree.toggle() } label: {
                Label(model.showsTree ? "Close design tree" : "Open design tree", systemImage: "sidebar.left")
            }
            .buttonStyle(CommandStyle(isLit: model.showsTree))
            // The PropertyManager has the place of the tree then.
            .disabled(model.session != nil || model.draft != nil)
            ForEach(CommandTab.allCases, id: \.self) { tab in
                Button { model.tab = tab; model.showsCommands = true } label: {
                    Text(title(tab)).fontWeight(model.tab == tab ? .semibold : .regular).padding(.horizontal, 10)
                }
                .buttonStyle(CommandStyle(isLit: model.tab == tab))
                .accessibilityAddTraits(model.tab == tab ? .isSelected : [])
            }
            Spacer(minLength: 0)
            Button { model.showsCommands.toggle() } label: {
                Label(model.showsCommands ? "Close commands" : "Open commands",
                      systemImage: model.showsCommands ? "chevron.up" : "chevron.down")
            }
            .buttonStyle(CommandStyle())
        }
        .labelStyle(.iconOnly)
        .lineLimit(1)
        .padding(.horizontal, 6)
    }

    private func title(_ tab: CommandTab) -> LocalizedStringKey {
        switch tab {
        case .features: return "Features"
        case .sketch: return "Sketch"
        case .evaluate: return "Evaluate"
        }
    }

    @ViewBuilder private var commands: some View {
        switch model.tab {
        case .features:
            extrude("Extruded Boss/Base", "cube.fill", .add)
            extrude("Extruded Cut", "cube.transparent", .cut)
            CommandButton(title: "Import STEP", isWide: true, action: { isImporting = true }) {
                Image(systemName: "square.and.arrow.down")
            }
            .disabled(!model.canImport)
        case .sketch: sketchCommands
        case .evaluate: evaluation
        }
    }

    private func extrude(_ title: LocalizedStringKey, _ icon: String, _ operation: PartFeature.Operation) -> some View {
        CommandButton(title: title, isWide: true,
                      isLit: model.choice == EditorModel.PlaneChoice(operation: operation)
                          || (model.session == nil && model.draft?.feature.operation == operation),
                      action: { model.beginExtrude(operation) }) {
            Image(systemName: icon).foregroundStyle(Color.solid)
        }
        .disabled(!model.canExtrude(operation))
    }

    @ViewBuilder private var sketchCommands: some View {
        if model.session == nil {
            CommandButton(title: "Sketch", isWide: true,
                          isLit: model.choice == EditorModel.PlaneChoice(operation: nil),
                          action: { model.beginSketch() }) {
                Image(systemName: "pencil.and.outline")
            }
            .disabled(!model.isIdle)
        } else {
            CommandButton(title: "Exit Sketch", isWide: true, action: { model.finishSketch() }) {
                Image(systemName: "rectangle.portrait.and.arrow.right").foregroundStyle(Color.green)
            }
            .disabled(!model.canFinishSketch)
        }
        Group {
            tool(.line, "Line", "line.diagonal")
            tool(.rectangle, "Corner Rectangle", "rectangle")
            tool(.circle, "Circle", "circle")
            CommandButton(title: "Smart Dimension", isWide: true, action: { model.smartDimension() }) {
                Image(systemName: "ruler")
            }
        }
        .disabled(model.session == nil)
        ForEach(SketchRelation.allCases, id: \.self) { relation in
            let action = relation.action(in: model.session)
            // The English name is too long for the narrow width.
            CommandButton(title: title(relation), isWide: relation == .perpendicular, action: {
                if let action { model.edit { try $0.perform(action) } }
            }) {
                RelationIcon(relation: relation).stroke(lineWidth: 2).frame(width: 22, height: 22)
            }
            .disabled(action == nil)
        }
    }

    private func tool(_ tool: SketchTool, _ title: LocalizedStringKey, _ icon: String) -> some View {
        CommandButton(title: title, isWide: tool == .rectangle, isLit: model.session?.tool == tool,
                      action: { model.edit { $0.toggle(tool) } }) {
            Image(systemName: icon)
        }
    }

    private func title(_ relation: SketchRelation) -> LocalizedStringKey {
        switch relation {
        case .coincident: return "Coincident"
        case .horizontal: return "Horizontal"
        case .vertical: return "Vertical"
        case .parallel: return "Parallel"
        case .perpendicular: return "Perpendicular"
        case .equal: return "Equal"
        case .tangent: return "Tangent"
        }
    }

    @ViewBuilder private var evaluation: some View {
        if let message = model.noSolidMessage {
            Text(verbatim: message).font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 10)
        } else {
            reading("Part size", model.mesh.map { mesh in
                [mesh.size.x, mesh.size.y, mesh.size.z].map(Measure.text).joined(separator: " × ") + " mm"
            })
            reading("Volume", model.mesh.map { "\($0.volume.formatted(.number.precision(.fractionLength(1)))) mm³" })
        }
        CommandButton(title: "Measure performance", isWide: true, action: { model.startMeasurement() }) {
            Image(systemName: "speedometer")
        }
        .disabled(!model.isIdle || model.document.features.isEmpty)
    }

    private func reading(_ title: LocalizedStringKey, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value ?? "–").font(.subheadline).monospacedDigit()
        }
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
    }
}

/// An icon above its name.
private struct CommandButton<Icon: View>: View {
    let title: LocalizedStringKey
    var isWide = false
    var isLit = false
    let action: () -> Void
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                icon().font(.title2).frame(height: 26)
                Text(title).font(.caption).foregroundStyle(Color.primary)
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.75)
            }
            .frame(width: isWide ? 100 : 72, height: 64)
        }
        .buttonStyle(CommandStyle(isLit: isLit))
        .accessibilityAddTraits(isLit ? .isSelected : [])
    }
}
