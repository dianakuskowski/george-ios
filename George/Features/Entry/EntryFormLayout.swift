import GeorgeCore

/// THE ONE PLACE that decides which reading boxes appear on the entry form and in what order.
///
/// The entry flow is expected to change after real-world use. To reorder, remove or regroup
/// fields, edit `standard` below. Nothing in the data layer, PDF or CSV depends on this file.
struct EntryFormLayout {
    enum Block: Hashable {
        /// Top and bottom number side by side.
        case bloodPressure
        case single(ReadingField)

        var fields: [ReadingField] {
            switch self {
            case .bloodPressure: return [.systolic, .diastolic]
            case .single(let field): return [field]
            }
        }

        var title: String {
            switch self {
            case .bloodPressure: return "Blood pressure"
            case .single(let field):
                switch field {
                case .systolic: return "Top number"
                case .diastolic: return "Bottom number"
                case .pulse: return "Pulse"
                case .weight: return "Weight"
                case .glucose: return "Glucose"
                }
            }
        }

        var unit: String { fields.first?.unit ?? "" }
    }

    var blocks: [Block]
    /// Whether the first box gets the keyboard as soon as the screen opens.
    var focusesFirstFieldOnOpen = true
    /// Whether the cursor jumps to the next box when a value is clearly complete.
    var autoAdvances = true

    static let standard = EntryFormLayout(blocks: [
        .bloodPressure,
        .single(.pulse),
        .single(.weight),
        .single(.glucose)
    ])

    /// The order the keyboard moves through the boxes.
    var focusOrder: [ReadingField] { blocks.flatMap(\.fields) }

    func field(after field: ReadingField) -> ReadingField? {
        guard let index = focusOrder.firstIndex(of: field), index + 1 < focusOrder.count else { return nil }
        return focusOrder[index + 1]
    }
}
