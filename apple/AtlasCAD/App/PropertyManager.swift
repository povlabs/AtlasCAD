import SwiftUI
import UIKit

/// Name, confirm and cancel above settings that scroll.
private struct PropertyManager<Content: View>: View {
    @State private var keyboard: CGFloat = 0
    let title: String
    let icon: String
    let canConfirm: Bool
    let confirm: () -> Void
    let cancel: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Image(systemName: icon).foregroundStyle(Color.brand)
                Text(verbatim: title).font(.headline).lineLimit(1).minimumScaleFactor(0.7).padding(.leading, 6)
                Spacer(minLength: 4)
                Button(action: confirm) {
                    Label("OK", systemImage: "checkmark").foregroundStyle(Color.green)
                }
                .disabled(!canConfirm)
                Button(action: cancel) {
                    Label("Cancel", systemImage: "xmark").foregroundStyle(Color.red)
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(CommandStyle())
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .frame(height: 48)
            .background(Color.chrome)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    // The keyboard covers the panel, so its last row must scroll above it.
                    .padding(.bottom, keyboard)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            keyboard = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.height ?? 0
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboard = 0
        }
    }
}

/// One of a few values, side by side.
private struct ChoiceRow<Value: Hashable>: View {
    let title: LocalizedStringKey
    let options: [(value: Value, name: LocalizedStringKey)]
    let current: Value
    let choose: (Value) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                ForEach(options, id: \.value) { option in
                    Button { choose(option.value) } label: {
                        Text(option.name).font(.subheadline).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .buttonStyle(CommandStyle(isLit: option.value == current, isFramed: true, fillsWidth: true))
                    .accessibilityAddTraits(option.value == current ? .isSelected : [])
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title))
    }
}

/// A number in millimetres. The whole frame takes the tap.
private struct NumberField: View {
    let title: LocalizedStringKey
    @Binding var text: String
    @FocusState private var isTyping: Bool

    var body: some View {
        HStack(spacing: 4) {
            TextField("", text: $text)
                .keyboardType(.decimalPad)
                .monospacedDigit()
                .focused($isTyping)
                .accessibilityLabel(Text(title))
            Text(verbatim: "mm").foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 44)
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(isTyping ? Color.brand : Color.outline) }
        .contentShape(Rectangle())
        .onTapGesture { isTyping = true }
    }
}

/// The open sketch. Its relations are commands of the Sketch tab.
struct SketchPanel: View {
    @ObservedObject var model: EditorModel
    let session: SketchSession

    var body: some View {
        PropertyManager(title: model.document.sketchName(session.feature), icon: "pencil.and.outline",
                        canConfirm: model.canFinishSketch, confirm: { model.finishSketch() },
                        cancel: { model.cancelSketch() }) {
            Button { model.edit { $0.tool = .select } } label: { Label("Select", systemImage: "hand.point.up.left") }
                .buttonStyle(CommandStyle(isLit: session.tool == .select, isFramed: true, fillsWidth: true))
                .accessibilityAddTraits(session.tool == .select ? .isSelected : [])
            if !session.offers.isEmpty {
                SizeForm(offers: session.offers, sketch: session.sketch, model: model)
                    .id(session.offers.map(\.id))
            } else if !session.selection.isEmpty {
                actions
            } else {
                Text(hint(session.tool)).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func hint(_ tool: SketchTool) -> LocalizedStringKey {
        switch tool {
        case .select: return "Tap curves or points to select them. Drag a point to move it. Tap a size to change it."
        case .line: return "Drag to draw a line. Start on an end point to continue from it."
        case .rectangle: return "Drag from one corner to the opposite one."
        case .circle: return "Drag from the centre outwards."
        }
    }

    @ViewBuilder private var actions: some View {
        Group {
            ForEach(session.sketch.actions(for: session.selection)) { action in
                if case .dimension(let kind) = action {
                    Button(title(kind)) { model.request = .action(action) }
                }
            }
            if session.selection.contains(where: { $0.entity != 0 }) {
                Button("Construction Geometry") { model.edit { try $0.toggleConstruction() } }
                Button("Delete", role: .destructive) { model.edit { try $0.deleteSelection() } }
            }
        }
        .buttonStyle(CommandStyle(isFramed: true, fillsWidth: true))
    }

    private func title(_ kind: SketchConstraint.Kind) -> LocalizedStringKey {
        switch kind {
        case .distanceX: return "X distance"
        case .distanceY: return "Y distance"
        case .diameter: return "Diameter"
        default: return "Length"
        }
    }
}

/// Exact sizes for what was just drawn.
private struct SizeForm: View {
    let offers: [SizeOffer]
    let sketch: Sketch
    let model: EditorModel
    @State private var texts: [UInt32: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(offers) { offer in
                Text(title(offer.label)).font(.subheadline).foregroundStyle(.secondary)
                NumberField(title: title(offer.label),
                            text: Binding(get: { texts[offer.id] ?? current(offer) }, set: { texts[offer.id] = $0 }))
            }
            HStack(spacing: 8) {
                Button("Set") {
                    let sizes = offers.compactMap { offer in
                        Measure.parse(texts[offer.id] ?? current(offer)).map { (offer: offer, size: $0) }
                    }
                    model.edit { try $0.accept(sizes) }
                }
                .buttonStyle(CommandStyle(isLit: true, isFramed: true, fillsWidth: true))
                Button("Skip") { model.edit { $0.dismissOffers() } }
                    .buttonStyle(CommandStyle(isFramed: true, fillsWidth: true))
            }
        }
    }

    private func current(_ offer: SizeOffer) -> String {
        sketch.measure(offer.kind, .curve(offer.curve), .curve(offer.curve)).map(Measure.field) ?? ""
    }

    private func title(_ label: SizeOffer.Label) -> LocalizedStringKey {
        switch label {
        case .length: return "Length"
        case .width: return "Width"
        case .height: return "Height"
        case .diameter: return "Diameter"
        }
    }
}

/// The extrude settings. Give it the feature's ID as its identity: the typed
/// distance belongs to one feature.
struct ExtrudePanel: View {
    @ObservedObject private var model: EditorModel
    private let draft: EditorModel.Draft
    @State private var distance: String
    private static let operations: [(value: PartFeature.Operation, name: LocalizedStringKey)] = [
        (value: .add, name: "Add material"), (value: .cut, name: "Cut"),
    ]
    private static let range = 0.001...100_000.0

    init(model: EditorModel, draft: EditorModel.Draft) {
        self.model = model
        self.draft = draft
        _distance = State(initialValue: Measure.field(draft.feature.distance))
    }

    var body: some View {
        PropertyManager(title: name, icon: draft.feature.operation == .cut ? "cube.transparent" : "cube.fill",
                        canConfirm: draft.isChecked && draft.failure == nil && showsDraft,
                        confirm: { model.acceptDraft() }, cancel: { model.cancelDraft() }) {
            if let failure = draft.failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Color.red).font(.subheadline)
            }
            ChoiceRow(title: "Extent", options: extents, current: draft.feature.extent) { new in
                model.changeDraft { $0.extent = new }
            }
            if draft.feature.extent != .throughAll { depth }
            ChoiceRow(title: "Operation", options: Self.operations,
                      current: draft.feature.operation) { new in
                model.changeDraft { $0.operation = new }
            }
            Button("Edit Sketch") { model.editSketch(of: draft.feature.id) }
                .buttonStyle(CommandStyle(isFramed: true, fillsWidth: true))
            if !draft.isNew {
                Button("Delete", role: .destructive) { model.deleteFeature(draft.feature.id) }
                    .buttonStyle(CommandStyle(isFramed: true, fillsWidth: true))
            }
        }
        .disabled(model.isCommitting)
    }

    /// The name the tree shows once this is confirmed.
    private var name: String {
        var next = model.document
        next.put(draft.feature)
        return next.featureName(draft.feature.id) ?? ""
    }

    private var extents: [(value: PartFeature.Extent, name: LocalizedStringKey)] {
        var options: [(value: PartFeature.Extent, name: LocalizedStringKey)] = [
            (value: .oneSide, name: "Blind"), (value: .symmetric, name: "Mid Plane"),
        ]
        if draft.feature.operation == .cut { options.append((value: .throughAll, name: "Through All")) }
        return options
    }

    @ViewBuilder private var depth: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Depth").font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                step(-1, "Decrease depth", "minus")
                NumberField(title: "Depth", text: $distance)
                    .onChange(of: distance) { _, _ in apply() }
                step(1, "Increase depth", "plus")
            }
        }
        if draft.feature.extent == .oneSide {
            Button { model.changeDraft { $0.reversed.toggle() } } label: {
                Label("Flip direction", systemImage: "arrow.up.arrow.down")
            }
            .buttonStyle(CommandStyle(isLit: draft.feature.reversed, isFramed: true, fillsWidth: true))
        }
    }

    private func step(_ change: Double, _ title: LocalizedStringKey, _ icon: String) -> some View {
        let value = draft.feature.distance + change
        return Button {
            distance = Measure.field(value)
            model.changeDraft { $0.distance = value }
        } label: { Label(title, systemImage: icon).labelStyle(.iconOnly) }
            .buttonStyle(CommandStyle(isFramed: true))
            .disabled(!Self.range.contains(value))
    }

    /// Whether the number on screen is the one that would be used.
    private var showsDraft: Bool {
        draft.feature.extent == .throughAll
            || Measure.parse(distance).map(Measure.field) == Measure.field(draft.feature.distance)
    }

    private func apply() {
        // Text that only shows the current value is not an edit.
        guard let value = Measure.parse(distance), value > 0,
              let current = model.draft?.feature.distance, Measure.field(current) != distance else { return }
        model.changeDraft { $0.distance = value }
    }
}
