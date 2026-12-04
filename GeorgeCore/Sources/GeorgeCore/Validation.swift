import Foundation

/// One box on the entry form.
public enum ReadingField: String, CaseIterable, Sendable, Hashable {
    case systolic, diastolic, pulse, weight, glucose

    public var displayName: String {
        switch self {
        case .systolic: return "Top number (systolic)"
        case .diastolic: return "Bottom number (diastolic)"
        case .pulse: return "Pulse"
        case .weight: return "Weight"
        case .glucose: return "Glucose"
        }
    }

    public var unit: String {
        switch self {
        case .systolic, .diastolic: return "mmHg"
        case .pulse: return "bpm"
        case .weight: return "lb"
        case .glucose: return "mg/dL"
        }
    }

    public var allowsDecimal: Bool { self == .weight }
}

/// Values outside these ranges trigger a "did you mean?" question. They never block saving.
/// This is typo detection only, not medical judgement.
public struct ValidationRanges: Sendable {
    public var systolic: ClosedRange<Double> = 70...220
    public var diastolic: ClosedRange<Double> = 40...130
    public var pulse: ClosedRange<Double> = 35...180
    public var weight: ClosedRange<Double> = 80...400
    public var glucose: ClosedRange<Double> = 40...400

    public init() {}
    public static let standard = ValidationRanges()

    public func range(for field: ReadingField) -> ClosedRange<Double> {
        switch field {
        case .systolic: return systolic
        case .diastolic: return diastolic
        case .pulse: return pulse
        case .weight: return weight
        case .glucose: return glucose
        }
    }
}

/// The text typed into each box, exactly as typed.
public struct RawReadings: Equatable, Sendable {
    public var systolic = ""
    public var diastolic = ""
    public var pulse = ""
    public var weight = ""
    public var glucose = ""

    public init(systolic: String = "", diastolic: String = "", pulse: String = "", weight: String = "", glucose: String = "") {
        self.systolic = systolic
        self.diastolic = diastolic
        self.pulse = pulse
        self.weight = weight
        self.glucose = glucose
    }

    public init(_ readings: Readings) {
        if let bp = readings.bloodPressure {
            systolic = String(bp.systolic)
            diastolic = String(bp.diastolic)
        }
        if let pulse = readings.pulse { self.pulse = String(pulse) }
        if let weight = readings.weight { self.weight = ReadingFormat.weight(weight) }
        if let glucose = readings.glucose { self.glucose = String(glucose) }
    }

    public subscript(field: ReadingField) -> String {
        get {
            switch field {
            case .systolic: return systolic
            case .diastolic: return diastolic
            case .pulse: return pulse
            case .weight: return weight
            case .glucose: return glucose
            }
        }
        set {
            switch field {
            case .systolic: systolic = newValue
            case .diastolic: diastolic = newValue
            case .pulse: pulse = newValue
            case .weight: weight = newValue
            case .glucose: glucose = newValue
            }
        }
    }

    public var isBlank: Bool {
        ReadingField.allCases.allSatisfy { self[$0].trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

/// Things that stop a save because there is nothing sensible to store.
public enum ValidationProblem: Equatable, Sendable {
    case nothingEntered
    case incompleteBloodPressure
    case notANumber(ReadingField)

    public var message: String {
        switch self {
        case .nothingEntered:
            return "Enter at least one reading before saving."
        case .incompleteBloodPressure:
            return "Blood pressure needs both numbers. Fill in the missing one, or clear both."
        case .notANumber(let field):
            return "\(field.displayName) does not look like a number. Please check it."
        }
    }
}

/// Things worth a "did you mean?" question. The user can always save anyway.
public enum ValidationWarning: Equatable, Sendable {
    case outOfRange(field: ReadingField, typed: String)
    case systolicNotAboveDiastolic(systolic: Int, diastolic: Int)

    public var message: String {
        switch self {
        case .outOfRange(let field, let typed):
            // About the typing, not the health value: George gives no medical interpretation (BRIEF.md).
            return "\(field.displayName) is \(typed) \(field.unit). Please check this was typed correctly."
        case .systolicNotAboveDiastolic(let systolic, let diastolic):
            return "The top number (\(systolic)) is usually higher than the bottom number (\(diastolic)). They may be swapped."
        }
    }

    /// The whole "Did you mean this?" message, kept short so every warning stays visible in the
    /// alert at the largest text sizes: one line per value, single line breaks, one closing request.
    public static func combinedMessage(_ warnings: [ValidationWarning]) -> String {
        var values: [String] = []
        var others: [String] = []
        for warning in warnings {
            switch warning {
            case .outOfRange(let field, let typed):
                values.append("\(field.displayName) is \(typed) \(field.unit).")
            case .systolicNotAboveDiastolic:
                others.append(warning.message)
            }
        }
        var lines: [String] = []
        if values.count == 1 {
            lines.append(values[0] + " Please check this was typed correctly.")
        } else if values.count > 1 {
            lines += values
            lines.append("Please check these were typed correctly.")
        }
        lines += others
        return lines.joined(separator: "\n")
    }
}

public enum ValidationOutcome: Equatable, Sendable {
    case blocked(ValidationProblem)
    case ok(Readings, warnings: [ValidationWarning])
}

public enum Validator {
    public static func validate(_ raw: RawReadings, ranges: ValidationRanges = .standard) -> ValidationOutcome {
        if raw.isBlank { return .blocked(.nothingEntered) }

        var parsed: [ReadingField: Double] = [:]
        for field in ReadingField.allCases {
            let text = raw[field].trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            guard let value = parse(text, allowsDecimal: field.allowsDecimal) else {
                return .blocked(.notANumber(field))
            }
            parsed[field] = value
        }

        let hasSystolic = parsed[.systolic] != nil
        let hasDiastolic = parsed[.diastolic] != nil
        if hasSystolic != hasDiastolic { return .blocked(.incompleteBloodPressure) }

        var readings = Readings()
        if let systolic = parsed[.systolic], let diastolic = parsed[.diastolic] {
            readings.bloodPressure = BloodPressure(systolic: Int(systolic), diastolic: Int(diastolic))
        }
        readings.pulse = parsed[.pulse].map { Int($0) }
        readings.weight = parsed[.weight].map(Readings.roundWeight)
        readings.glucose = parsed[.glucose].map { Int($0) }

        var warnings: [ValidationWarning] = []
        for field in ReadingField.allCases {
            guard let value = parsed[field] else { continue }
            if !ranges.range(for: field).contains(value) {
                warnings.append(.outOfRange(field: field, typed: raw[field].trimmingCharacters(in: .whitespaces)))
            }
        }
        if let bp = readings.bloodPressure, bp.systolic <= bp.diastolic {
            warnings.append(.systolicNotAboveDiastolic(systolic: bp.systolic, diastolic: bp.diastolic))
        }
        return .ok(readings, warnings: warnings)
    }

    /// Accepts digits, and for weight one decimal separator ("." or ","; some keyboards show a comma).
    static func parse(_ text: String, allowsDecimal: Bool) -> Double? {
        let normalized = text.replacingOccurrences(of: ",", with: ".")
        if allowsDecimal {
            let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count <= 2, parts.allSatisfy({ $0.allSatisfy(\.isASCIIDigit) }) else { return nil }
            guard !(parts.first ?? "").isEmpty else { return nil }
            guard let value = Double(normalized.hasSuffix(".") ? String(normalized.dropLast()) : normalized) else { return nil }
            return value > 0 ? value : nil
        }
        guard normalized.allSatisfy(\.isASCIIDigit), let value = Int(normalized), value > 0 else { return nil }
        return Double(value)
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}

/// Keeps typed text clean and decides when the cursor should jump to the next box.
public enum FieldInput {
    /// Strips anything that is not a digit (or one decimal point for weight) and caps the length.
    public static func sanitize(_ text: String, for field: ReadingField) -> String {
        if field.allowsDecimal {
            var result = ""
            var seenSeparator = false
            var decimals = 0
            var wholeDigits = 0
            for character in text {
                if character.isASCII && character.isNumber {
                    if seenSeparator {
                        guard decimals < 1 else { continue }
                        decimals += 1
                    } else {
                        guard wholeDigits < 3 else { continue }
                        wholeDigits += 1
                    }
                    result.append(character)
                } else if (character == "." || character == ",") && !seenSeparator && wholeDigits > 0 {
                    seenSeparator = true
                    result.append(".")
                }
            }
            return result
        }
        return String(text.filter { $0.isASCII && $0.isNumber }.prefix(3))
    }

    /// True when the value is clearly finished, so focus can move on without a tap.
    /// Deliberately cautious: it only fires when no further digit could make sense.
    /// A "Next" key is always available for the other cases.
    public static func isComplete(_ text: String, for field: ReadingField) -> Bool {
        let digits = text.filter { $0.isASCII && $0.isNumber }
        guard let first = digits.first?.wholeNumberValue else { return false }
        switch field {
        case .systolic, .pulse:
            // 30-99 cannot gain a third digit; 100-299 needs three.
            return digits.count >= 3 || (digits.count == 2 && first >= 3)
        case .diastolic:
            return digits.count >= 3 || (digits.count == 2 && first >= 2)
        case .weight:
            // Finished once a tenth has been typed, e.g. 182.4
            guard let dot = text.firstIndex(of: ".") else { return false }
            return text.distance(from: dot, to: text.endIndex) == 2
        case .glucose:
            // Two-digit and three-digit values are both common, so wait for three.
            return digits.count >= 3
        }
    }
}

public enum ReadingFormat {
    public static func weight(_ value: Double) -> String {
        let rounded = Readings.roundWeight(value)
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(format: "%.1f", rounded)
    }

    public static func bloodPressure(_ bp: BloodPressure) -> String {
        "\(bp.systolic)/\(bp.diastolic)"
    }
}
