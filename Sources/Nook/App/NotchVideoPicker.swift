import SwiftUI

/// Selects which visible Float video the Media controls target.
struct NotchVideoPicker: View {
    let videos: [FloatController]
    let selected: UUID?
    let titles: Bool
    let select: (UUID) -> Void

    @Environment(\.redactionReasons) private var redaction
    @Environment(\.colorSchemeContrast) private var contrast

    private struct Entry: Identifiable {
        let id: UUID
        let name: String
    }

    private var titlesVisible: Bool { titles && !redaction.contains(.privacy) }

    var body: some View {
        if videos.count > 1 {
            let entries = entries
            let hasOverflow = entries.count > 3
            HStack(spacing: 6) {
                ForEach(entries.prefix(hasOverflow ? 2 : 3)) { entry in
                    Button {
                        select(entry.id)
                    } label: {
                        pill(entry.name, active: entry.id == selected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(entry.name)
                    .accessibilityAddTraits(entry.id == selected ? .isSelected : [])
                    .help(entry.name)
                    .privacySensitive(titlesVisible)
                }
                if hasOverflow {
                    overflow(entries)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private var entries: [Entry] {
        let names = titlesVisible ? videos.map(\.displayName) : []
        let counts = Dictionary(grouping: names, by: { $0 })
        return videos.enumerated().map { index, video in
            let ordinal = "Video \(index + 1)"
            let name = titlesVisible ? names[index] : ordinal
            let label = (counts[name]?.count ?? 0) > 1 ? "\(name) (\(index + 1))" : name
            return Entry(id: video.state.id, name: label)
        }
    }

    private func overflow(_ entries: [Entry]) -> some View {
        let choice = entries.dropFirst(2).first { $0.id == selected }
        return Menu {
            ForEach(entries) { entry in
                Button {
                    select(entry.id)
                } label: {
                    if entry.id == selected {
                        Label(entry.name, systemImage: "checkmark")
                    } else {
                        Text(verbatim: entry.name)
                    }
                }
                .accessibilityLabel(entry.name)
                .accessibilityAddTraits(entry.id == selected ? .isSelected : [])
                .privacySensitive(titlesVisible)
            }
        } label: {
            pill(choice?.name ?? "More videos", active: choice != nil, icon: "chevron.down")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .menuOrder(.fixed)
        .accessibilityLabel("Choose a Float video")
        .accessibilityValue(choice?.name ?? "")
        .help("Choose a Float video")
        .privacySensitive(titlesVisible)
    }

    private func pill(_ title: String, active: Bool, icon: String? = nil) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .semibold))
                .opacity(active ? 1 : 0)
                .accessibilityHidden(true)
            Text(verbatim: title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .semibold))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(.white.opacity(active ? 1 : 0.77))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: 34)
        .background(.white.opacity(active ? 0.15 : 0.06), in: .capsule)
        .overlay {
            Capsule()
                .strokeBorder(.white.opacity(contrast == .increased ? 0.36 : active ? 0.23 : 0.09))
                .allowsHitTesting(false)
        }
        .contentShape(.capsule)
    }
}
