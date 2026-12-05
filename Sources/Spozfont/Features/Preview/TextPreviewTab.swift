import SwiftUI
import CoreText

// MARK: - Darstellung eines Mustertexts

/// Rendert den Text in einem Schnitt (inkl. Variationen, Features, Laufweite, Zeilenabstand).
struct SampleText: View {
    let model: PreviewModel
    let face: FontFace
    let text: String
    let size: CGFloat
    var singleLine = false

    var body: some View {
        if let ct = model.font(for: face, size: size) {
            let natural = CTFontGetAscent(ct) + CTFontGetDescent(ct) + CTFontGetLeading(ct)
            let extra = max(0, size * model.lineHeight - natural)
            Text(text.isEmpty ? face.fullName : text)
                .font(Font(ct))
                .tracking(size * model.tracking / 1000)
                .lineSpacing(extra)
                .multilineTextAlignment(model.alignment.textAlignment)
                .lineLimit(singleLine ? 1 : nil)
                .truncationMode(.tail)
                .foregroundStyle(model.foreground)
                .frame(maxWidth: .infinity, alignment: model.alignment.frameAlignment)
                .fixedSize(horizontal: false, vertical: !singleLine)
        } else {
            Label(face.unreadableHint, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Gemeinsame Bedienelemente

struct SampleTextField: View {
    @Bindable var model: PreviewModel

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            TextField("Mustertext", text: $model.text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
            Menu {
                ForEach(SampleTexts.all, id: \.0) { item in
                    Button(item.0) { model.text = item.1 }
                }
            } label: {
                Image(systemName: "text.book.closed")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Mustertext wählen")
        }
    }
}

struct SizeControl: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 8...200
    var quick: [Double] = [12, 24, 48, 72, 120]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "textformat.size").foregroundStyle(.secondary)
                Slider(value: Binding(get: { value }, set: { value = $0.rounded() }), in: range)
                    .controlSize(.small)
                Text("\(Int(value)) pt").monospacedDigit().font(.callout).frame(width: 52, alignment: .trailing)
            }
            HStack(spacing: 2) {
                ForEach(quick, id: \.self) { s in
                    Button("\(Int(s))") { value = s }
                        .buttonStyle(.borderless)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(value == s ? Color.accentColor : Color.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(value == s ? Color.accentColor.opacity(0.15) : Color.clear, in: Capsule())
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// Umkehren, Variationen, OpenType – kompakt in einer Zeile.
struct StyleButtons: View {
    @Bindable var model: PreviewModel
    let faces: [FontFace]
    var showAlignment = true
    @ViewState private var showVariations = false
    @ViewState private var showFeatures = false

    private var variableFace: FontFace? {
        model.focusedFace(in: faces.filter(\.isVariable)) ?? faces.first(where: \.isVariable)
    }

    var body: some View {
        HStack(spacing: 8) {
            if showAlignment {
                Picker("Ausrichtung", selection: $model.alignment) {
                    ForEach(PreviewAlignment.allCases) { a in Image(systemName: a.icon).tag(a) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Toggle(isOn: $model.inverted) { Image(systemName: "circle.lefthalf.filled") }
                .toggleStyle(.button)
                .help("Text- und Hintergrundfarbe umkehren")
            Spacer(minLength: 0)
            Button { showVariations.toggle() } label: {
                Label("Achsen", systemImage: "slider.horizontal.3")
                    .foregroundStyle(model.variations.isEmpty ? Color.primary : Color.accentColor)
            }
            .disabled(variableFace == nil)
            .help(variableFace == nil ? "Keine variable Schrift gewählt" : "Variable Achsen einstellen")
            .popover(isPresented: $showVariations, arrowEdge: .bottom) {
                if let f = variableFace { VariationControls(model: model, face: f) }
            }
            Button { showFeatures.toggle() } label: {
                Label(model.features.isEmpty ? "Features" : "Features (\(model.features.count))", systemImage: "wand.and.stars")
                    .foregroundStyle(model.features.isEmpty ? Color.primary : Color.accentColor)
            }
            .help("OpenType-Features ein-/ausschalten")
            .popover(isPresented: $showFeatures, arrowEdge: .bottom) {
                FeatureControls(model: model, faces: faces)
            }
        }
        .labelStyle(.iconOnly)
        .controlSize(.small)
    }
}

/// Auswahl eines einzelnen Schnitts, wenn mehrere gewählt sind.
struct FacePicker: View {
    @Bindable var model: PreviewModel
    let faces: [FontFace]

    var body: some View {
        if faces.count > 1 {
            Picker("Schnitt", selection: Binding(get: { model.focusedFace(in: faces)?.id ?? "" },
                                                 set: { model.focusedFaceID = $0 })) {
                ForEach(faces) { f in
                    Text(Set(faces.map(\.family)).count > 1 ? "\(f.family) \(f.style)" : f.style).tag(f.id)
                }
            }
            .labelsHidden()
            .controlSize(.small)
        }
    }
}

/// Leiste oberhalb der Vorschau.
struct ControlPanel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.bar)
    }
}

// MARK: - Reiter „Text“

struct TextPreviewTab: View {
    @Bindable var model: PreviewModel
    let faces: [FontFace]
    @Environment(LibraryStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            ControlPanel {
                SampleTextField(model: model)
                SizeControl(value: Binding(get: { store.detailPreviewSize }, set: { store.detailPreviewSize = $0 }))
                HStack(spacing: 12) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.and.down").foregroundStyle(.secondary).help("Zeilenabstand")
                        Slider(value: $model.lineHeight, in: 0.8...2.5).controlSize(.mini)
                        Text(String(format: "%.2f", model.lineHeight)).font(.caption.monospacedDigit()).frame(width: 30)
                    }
                    .onTapGesture(count: 2) { model.lineHeight = 1.2 }
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.left.and.right").foregroundStyle(.secondary).help("Laufweite (1/1000 Geviert)")
                        Slider(value: Binding(get: { model.tracking }, set: { model.tracking = $0.rounded() }), in: -100...300)
                            .controlSize(.mini)
                        Text("\(Int(model.tracking))").font(.caption.monospacedDigit()).frame(width: 30)
                    }
                    .onTapGesture(count: 2) { model.tracking = 0 }
                }
                StyleButtons(model: model, faces: faces)
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    ForEach(faces) { face in
                        VStack(alignment: .leading, spacing: 6) {
                            FaceLabel(face: face, faces: faces, color: model.foreground)
                            SampleText(model: model, face: face, text: model.text, size: store.detailPreviewSize)
                        }
                    }
                }
                .padding(18)
            }
            .background(model.background)
        }
    }
}

struct FaceLabel: View {
    let face: FontFace
    let faces: [FontFace]
    var color: Color = .secondary

    var body: some View {
        let multiFamily = Set(faces.map(\.family)).count > 1
        HStack(spacing: 6) {
            Text(multiFamily ? "\(face.family) · \(face.style)" : face.style)
                .font(.caption.weight(.medium))
            if face.isVariable {
                Text("VAR").font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(lineWidth: 0.5))
            }
        }
        .foregroundStyle(color.opacity(0.55))
        .lineLimit(1)
    }
}

// MARK: - Reiter „Wasserfall“

struct WaterfallTab: View {
    @Bindable var model: PreviewModel
    let faces: [FontFace]
    static let sizes: [CGFloat] = [9, 10, 11, 12, 14, 16, 18, 24, 30, 36, 48, 60, 72, 96]

    var body: some View {
        VStack(spacing: 0) {
            ControlPanel {
                SampleTextField(model: model)
                HStack {
                    FacePicker(model: model, faces: faces)
                    Spacer(minLength: 0)
                }
                StyleButtons(model: model, faces: faces, showAlignment: false)
            }
            Divider()
            if let face = model.focusedFace(in: faces) {
                ScrollView([.vertical]) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(Self.sizes, id: \.self) { size in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("\(Int(size))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(model.foreground.opacity(0.45))
                                    .frame(width: 24, alignment: .trailing)
                                SampleText(model: model, face: face, text: model.text.replacingOccurrences(of: "\n", with: " "),
                                           size: size, singleLine: true)
                            }
                        }
                    }
                    .padding(18)
                }
                .background(model.background)
            }
        }
    }
}

// MARK: - Reiter „Vergleich“

struct CompareTab: View {
    @Bindable var model: PreviewModel
    let faces: [FontFace]

    var body: some View {
        VStack(spacing: 0) {
            ControlPanel {
                SampleTextField(model: model)
                SizeControl(value: $model.compareSize, range: 8...160, quick: [14, 24, 36, 48, 72])
                HStack {
                    Toggle("Einzeilig", isOn: $model.compareSingleLine).toggleStyle(.checkbox).controlSize(.small)
                    Spacer()
                    Text("\(faces.count) Schnitte").font(.caption).foregroundStyle(.secondary)
                }
                StyleButtons(model: model, faces: faces, showAlignment: false)
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(faces.enumerated()), id: \.element.id) { i, face in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("\(face.family) · \(face.style)").font(.caption.weight(.medium))
                                Spacer()
                                Text(face.format.rawValue).font(.caption2)
                            }
                            .foregroundStyle(model.foreground.opacity(0.5))
                            .lineLimit(1)
                            SampleText(model: model, face: face,
                                       text: model.compareSingleLine ? model.text.replacingOccurrences(of: "\n", with: " ") : model.text,
                                       size: model.compareSize, singleLine: model.compareSingleLine)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(i.isMultiple(of: 2) ? Color.clear : model.foreground.opacity(0.035))
                    }
                }
                .padding(.vertical, 8)
            }
            .background(model.background)
        }
    }
}
