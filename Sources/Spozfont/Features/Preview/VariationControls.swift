import SwiftUI
import CoreText

/// Eine Achse einer variablen Schrift.
struct VariationAxis: Identifiable, Hashable, Sendable {
    let tag: String
    let name: String
    let min: Double
    let max: Double
    let defaultValue: Double
    let hidden: Bool
    var id: String { tag }
}

/// Benannte Instanz (z. B. „Bold Condensed“) einer variablen Schrift.
struct VariationInstance: Identifiable, Hashable, Sendable {
    let name: String
    let values: [String: Double]
    var id: String { name + values.description }
}

enum VariationReader {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var axisCache: [String: [VariationAxis]] = [:]
    nonisolated(unsafe) private static var instanceCache: [String: [VariationInstance]] = [:]

    static func axes(for face: FontFace) -> [VariationAxis] {
        lock.lock(); if let hit = axisCache[face.id] { lock.unlock(); return hit }; lock.unlock()
        var result: [VariationAxis] = []
        if let font = FontCache.shared.font(for: face, size: 12),
           let list = CTFontCopyVariationAxes(font) as? [[CFString: Any]] {
            for a in list {
                guard let idNum = a[kCTFontVariationAxisIdentifierKey] as? NSNumber,
                      let mn = (a[kCTFontVariationAxisMinimumValueKey] as? NSNumber)?.doubleValue,
                      let mx = (a[kCTFontVariationAxisMaximumValueKey] as? NSNumber)?.doubleValue else { continue }
                let tag = FontScanner.fourCC(idNum.uint32Value)
                let def = (a[kCTFontVariationAxisDefaultValueKey] as? NSNumber)?.doubleValue ?? mn
                var name = (a[kCTFontVariationAxisNameKey] as? String) ?? ""
                if name.isEmpty { name = TypoNames.axis(tag) }
                let hidden = (a[kCTFontVariationAxisHiddenKey] as? NSNumber)?.boolValue ?? false
                result.append(VariationAxis(tag: tag, name: name, min: mn, max: mx, defaultValue: def, hidden: hidden))
            }
        }
        lock.lock(); axisCache[face.id] = result; lock.unlock()
        return result
    }

    /// Benannte Instanzen aus der Datei (CoreText liefert sie als eigene Deskriptoren).
    static func instances(for face: FontFace) -> [VariationInstance] {
        lock.lock(); if let hit = instanceCache[face.id] { lock.unlock(); return hit }; lock.unlock()
        var result: [VariationInstance] = []
        var seen = Set<String>()
        if let all = CTFontManagerCreateFontDescriptorsFromURL(face.url as CFURL) as? [CTFontDescriptor] {
            for d in all {
                guard let v = CTFontDescriptorCopyAttribute(d, kCTFontVariationAttribute) as? [NSNumber: NSNumber], !v.isEmpty else { continue }
                if let fam = CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String, fam != face.family { continue }
                var name = (CTFontDescriptorCopyAttribute(d, kCTFontStyleNameAttribute) as? String) ?? ""
                if name.isEmpty {
                    let f = CTFontCreateWithFontDescriptor(d, 12, nil)
                    name = (CTFontCopyName(f, kCTFontStyleNameKey) as String?) ?? ""
                }
                guard !name.isEmpty, seen.insert(name).inserted else { continue }
                var values: [String: Double] = [:]
                for (k, val) in v { values[FontScanner.fourCC(k.uint32Value)] = val.doubleValue }
                result.append(VariationInstance(name: name, values: values))
            }
        }
        lock.lock(); instanceCache[face.id] = result; lock.unlock()
        return result
    }
}

/// Schieberegler für alle Achsen + Menü mit benannten Instanzen.
struct VariationControls: View {
    @Bindable var model: PreviewModel
    let face: FontFace

    var body: some View {
        let axes = VariationReader.axes(for: face).filter { !$0.hidden && $0.max > $0.min }
        let instances = VariationReader.instances(for: face)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Variable Achsen").font(.headline)
                Spacer()
                Button("Zurücksetzen") { model.variations = [:] }
                    .disabled(model.variations.isEmpty)
            }
            Text("\(face.family) \(face.style)").font(.caption).foregroundStyle(.secondary)
            if !instances.isEmpty {
                Menu {
                    ForEach(instances) { inst in
                        Button(inst.name) { model.variations = inst.values }
                    }
                } label: {
                    Label(currentInstanceName(instances) ?? "Benannte Instanz wählen", systemImage: "list.bullet")
                }
            }
            if axes.isEmpty {
                Text("Keine einstellbaren Achsen gefunden.").foregroundStyle(.secondary).font(.callout)
            }
            ForEach(axes) { axis in
                let value = model.variations[axis.tag] ?? axis.defaultValue
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(axis.name)
                        Text(axis.tag).font(.caption.monospaced()).foregroundStyle(.tertiary)
                        Spacer()
                        Text(format(value)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(get: { model.variations[axis.tag] ?? axis.defaultValue },
                                          set: { model.variations[axis.tag] = $0 }),
                           in: axis.min...axis.max) {
                        EmptyView()
                    } minimumValueLabel: {
                        Text(format(axis.min)).font(.caption2).foregroundStyle(.tertiary)
                    } maximumValueLabel: {
                        Text(format(axis.max)).font(.caption2).foregroundStyle(.tertiary)
                    }
                    .labelsHidden()
                }
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private func currentInstanceName(_ list: [VariationInstance]) -> String? {
        guard !model.variations.isEmpty else { return nil }
        return list.first { inst in
            inst.values.allSatisfy { k, v in abs((model.variations[k] ?? v) - v) < 0.01 }
                && model.variations.allSatisfy { k, v in inst.values[k].map { abs($0 - v) < 0.01 } ?? true }
        }?.name
    }

    private func format(_ v: Double) -> String {
        v.rounded() == v ? String(Int(v)) : String(format: "%.1f", v)
    }
}
