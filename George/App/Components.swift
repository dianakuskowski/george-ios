import GeorgeCore
import SwiftUI

// MARK: - Width

extension View {
    /// Keeps content at a comfortable reading width and centres it, so the iPad
    /// layout is not a stretched iPhone layout.
    func readableWidth(_ max: CGFloat = 700) -> some View {
        frame(maxWidth: max).frame(maxWidth: .infinity)
    }
}

// MARK: - Wrapping row of chips

/// Lays children out left to right and wraps to new lines, at any text size.
struct FlowLayout: Layout {
    var spacing: CGFloat = 10

    private struct Arrangement {
        var origins: [CGPoint] = []
        var sizes: [CGSize] = []
        var size: CGSize = .zero
    }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> Arrangement {
        var result = Arrangement()
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil))
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            result.origins.append(CGPoint(x: x, y: y))
            result.sizes.append(size)
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x - spacing)
        }
        result.size = CGSize(width: widest, height: y + lineHeight)
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(maxWidth: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(maxWidth: bounds.width, subviews: subviews)
        for (index, subview) in subviews.enumerated() {
            let origin = arrangement.origins[index]
            let size = arrangement.sizes[index]
            subview.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: ProposedViewSize(width: size.width, height: size.height)
            )
        }
    }
}

// MARK: - Sync status

/// "Backed up" or "Not backed up - check iCloud", always visible on the main screen. Tap for details.
struct SyncStatusBar: View {
    @EnvironmentObject private var sync: SyncMonitor
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showingDetails = false

    var body: some View {
        Button {
            showingDetails = true
        } label: {
            Group {
                if typeSize.isAccessibilitySize {
                    // Icon above the words, so the words get the full width and wrap only between words.
                    VStack(alignment: .leading, spacing: 4) {
                        Image(systemName: icon)
                            .accessibilityHidden(true)
                        Text(sync.status.headline)
                            .font(.headline)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: icon)
                            .imageScale(.large)
                            .accessibilityHidden(true)
                        Text(sync.status.headline)
                            .font(.headline)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "info.circle")
                            .accessibilityHidden(true)
                    }
                }
            }
            // Large enough to read, but never so large it pushes the reading boxes off the first screen.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(sync.status.isWarning ? Color.white : Color.primary)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(sync.status.isWarning ? Color.red : Color(.secondarySystemBackground))
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(sync.status.headline)
        .accessibilityHint("Explains what this means")
        .sheet(isPresented: $showingDetails) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(sync.status.headline).font(.title2.bold())
                        Text(sync.status.explanation).font(.title3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showingDetails = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var icon: String {
        switch sync.status {
        case .checking, .backingUp: return "arrow.triangle.2.circlepath.icloud"
        case .backedUp: return "checkmark.icloud.fill"
        case .notBackedUp: return "exclamationmark.icloud.fill"
        }
    }
}

// MARK: - Entry wording

enum EntryText {
    /// "BP 128/76", "Pulse 64", "182.4 lb", "Glucose 104"
    static func parts(_ readings: Readings) -> [String] {
        var parts: [String] = []
        if let bp = readings.bloodPressure { parts.append("BP \(ReadingFormat.bloodPressure(bp))") }
        if let pulse = readings.pulse { parts.append("Pulse \(pulse)") }
        if let weight = readings.weight { parts.append("\(ReadingFormat.weight(weight)) lb") }
        if let glucose = readings.glucose { parts.append("Glucose \(glucose)") }
        return parts
    }

    /// Spelled out for VoiceOver.
    static func spoken(_ record: EntryRecord) -> String {
        var parts: [String] = [record.timestamp.formatted(date: .omitted, time: .shortened)]
        let readings = record.readings
        if let bp = readings.bloodPressure { parts.append("Blood pressure \(bp.systolic) over \(bp.diastolic)") }
        if let pulse = readings.pulse { parts.append("Pulse \(pulse)") }
        if let weight = readings.weight { parts.append("Weight \(ReadingFormat.weight(weight)) pounds") }
        if let glucose = readings.glucose { parts.append("Glucose \(glucose)") }
        if readings.isEmpty { parts.append("No readings") }
        if !record.allTags.isEmpty { parts.append("Tags: \(record.allTags.joined(separator: ", "))") }
        if !record.note.isEmpty { parts.append("Note: \(record.note)") }
        return parts.joined(separator: ". ")
    }
}

/// One entry in a list: time, readings, tags, note.
struct EntryRow: View {
    let record: EntryRecord
    var showsDate = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(showsDate
                 ? record.timestamp.formatted(date: .abbreviated, time: .shortened)
                 : record.timestamp.formatted(date: .omitted, time: .shortened))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            let parts = EntryText.parts(record.readings)
            if parts.isEmpty {
                Text("No readings").font(.title3)
            } else {
                // One reading per line when the text is very large; otherwise flowing.
                FlowLayout(spacing: 14) {
                    ForEach(parts, id: \.self) { part in
                        Text(part).font(.title3.weight(.semibold))
                    }
                }
            }
            if !record.allTags.isEmpty {
                Text(record.allTags.joined(separator: ", "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if !record.note.isEmpty {
                Text(record.note)
                    .font(.body)
                    .lineLimit(3)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EntryText.spoken(record))
    }
}

// MARK: - Undo banner

/// A bar that offers to undo the last delete for a few seconds.
struct UndoBanner: View {
    let message: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(message)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Undo", action: undo)
                .font(.headline)
                .buttonStyle(.borderedProminent)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal)
        .padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
