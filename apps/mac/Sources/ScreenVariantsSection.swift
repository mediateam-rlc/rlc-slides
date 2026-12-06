import PresenterCore
import SwiftUI

/// RLC: "Versions for other screens" in the media inspector.
///
/// Lets a media item carry alternate files shaped for other screens, e.g. the
/// 1920x1080 online copy of a 2880x1152 LED background. When the item goes live
/// each screen draws the version closest to its own shape, and video versions
/// follow the primary's play / pause / seek.
struct ScreenVariantsSection: View {
    let model: AppModel
    let item: MediaItem

    var body: some View {
        Section {
            let variants = item.variants ?? []
            if variants.isEmpty {
                Text("One file is used on every screen. Add the same art at another size (for example 1920×1080 for online) and each screen will use the version that fits it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(variants, id: \.self) { id in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.media(id)?.name ?? "Missing media")
                        if let other = model.media(id) {
                            Text(Self.sizeLabel(other))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button {
                        remove(id)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Stop using this version")
                }
            }
            addMenu
        } header: {
            Text("Versions for Other Screens")
        } footer: {
            Text("This item: \(Self.sizeLabel(item))")
        }
    }

    private var addMenu: some View {
        let candidates = candidates()
        let suggested = candidates.filter { Self.baseName($0.name) == Self.baseName(item.name) }
        let others = candidates.filter { Self.baseName($0.name) != Self.baseName(item.name) }
        return Menu("Add Version…") {
            if !suggested.isEmpty {
                Section("Matching names") {
                    ForEach(suggested, id: \.id) { entry in
                        Button(label(for: entry)) { add(entry.id) }
                    }
                }
            }
            Section(suggested.isEmpty ? "Media" : "All media") {
                ForEach(others.prefix(300), id: \.id) { entry in
                    Button(label(for: entry)) { add(entry.id) }
                }
            }
        }
        .disabled(candidates.isEmpty)
    }

    private func candidates() -> [LibraryIndex.Entry] {
        let taken = Set(item.variants ?? []).union([item.id])
        return model.entries(of: .media)
            .filter { !taken.contains($0.id) }
            .filter { entry in
                guard let other = model.media(entry.id) else { return true }
                return other.mediaKind == item.mediaKind
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func label(for entry: LibraryIndex.Entry) -> String {
        guard let other = model.media(entry.id) else { return entry.name }
        return "\(entry.name)  (\(Self.sizeLabel(other)))"
    }

    private func add(_ id: String) {
        model.updateMedia(item.id) { media in
            var list = media.variants ?? []
            if !list.contains(id), id != media.id { list.append(id) }
            media.variants = list
        }
    }

    private func remove(_ id: String) {
        model.updateMedia(item.id) { media in
            let list = (media.variants ?? []).filter { $0 != id }
            media.variants = list.isEmpty ? nil : list
        }
    }

    static func sizeLabel(_ media: MediaItem) -> String {
        guard let w = media.pixelWidth, let h = media.pixelHeight, w > 0, h > 0 else {
            return "size unknown"
        }
        return "\(w)×\(h), \(aspectName(width: w, height: h))"
    }

    static func aspectName(width: Int, height: Int) -> String {
        let ratio = Double(width) / Double(height)
        let known: [(String, Double)] = [
            ("16:9", 16.0 / 9.0), ("2.5:1", 2.5), ("4:3", 4.0 / 3.0),
            ("9:16", 9.0 / 16.0), ("1:1", 1), ("21:9", 21.0 / 9.0), ("3:1", 3), ("2:1", 2),
        ]
        if let match = known.first(where: { abs($0.1 - ratio) / $0.1 < 0.02 }) {
            return match.0
        }
        return String(format: "%.2f:1", ratio)
    }

    /// A file name with sizes and screen words stripped, so
    /// "Advent Wk2 BG 2880x1152.png" and "Advent Wk2 BG 1920x1080.png" match.
    static func baseName(_ name: String) -> String {
        var text = name.lowercased()
        if let dot = text.lastIndex(of: "."), text.distance(from: dot, to: text.endIndex) <= 5 {
            text = String(text[..<dot])
        }
        let patterns = [
            #"\d{3,5}\s*[x×]\s*\d{3,5}"#,
            #"\b(\d{3,4}p|4k|uhd|hd)\b"#,
            #"\b(led|online|stream|wall|main|lobby|wide|lt)\b"#,
        ]
        for pattern in patterns {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespaces)
    }
}
