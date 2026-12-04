import XCTest
@testable import GeorgeCore

final class ValidationTests: XCTestCase {
    func testNothingEnteredIsBlocked() {
        XCTAssertEqual(Validator.validate(RawReadings()), .blocked(.nothingEntered))
        XCTAssertEqual(Validator.validate(RawReadings(pulse: "  ")), .blocked(.nothingEntered))
    }

    func testAnySubsetIsAccepted() {
        XCTAssertEqual(Validator.validate(RawReadings(pulse: "64")), .ok(Readings(pulse: 64), warnings: []))
        XCTAssertEqual(Validator.validate(RawReadings(weight: "182.4")), .ok(Readings(weight: 182.4), warnings: []))
        XCTAssertEqual(Validator.validate(RawReadings(glucose: "104")), .ok(Readings(glucose: 104), warnings: []))
        XCTAssertEqual(
            Validator.validate(RawReadings(systolic: "128", diastolic: "76", pulse: "64", weight: "182", glucose: "104")),
            .ok(Readings(bloodPressure: BloodPressure(systolic: 128, diastolic: 76), pulse: 64, weight: 182, glucose: 104), warnings: [])
        )
    }

    func testOutOfRangeWordingIsAboutTypingNotHealth() {
        let message = ValidationWarning.outOfRange(field: .glucose, typed: "450").message
        XCTAssertEqual(message, "Glucose is 450 mg/dL. Please check this was typed correctly.")
        XCTAssertFalse(message.lowercased().contains("unusual"))
    }

    func testCombinedMessageIsShortWithOneLinePerValue() {
        XCTAssertEqual(
            ValidationWarning.combinedMessage([.outOfRange(field: .glucose, typed: "450")]),
            ValidationWarning.outOfRange(field: .glucose, typed: "450").message
        )
        let several = ValidationWarning.combinedMessage([
            .outOfRange(field: .pulse, typed: "20"),
            .outOfRange(field: .glucose, typed: "450"),
            .systolicNotAboveDiastolic(systolic: 70, diastolic: 80)
        ])
        XCTAssertEqual(several, """
        Pulse is 20 bpm.
        Glucose is 450 mg/dL.
        Please check these were typed correctly.
        The top number (70) is usually higher than the bottom number (80). They may be swapped.
        """)
        XCTAssertFalse(several.contains("\n\n"))
    }

    func testHalfABloodPressureIsBlocked() {
        XCTAssertEqual(Validator.validate(RawReadings(systolic: "128")), .blocked(.incompleteBloodPressure))
        XCTAssertEqual(Validator.validate(RawReadings(diastolic: "76", pulse: "60")), .blocked(.incompleteBloodPressure))
    }

    func testOutOfRangeWarnsButNeverBlocks() {
        guard case .ok(let readings, let warnings) = Validator.validate(RawReadings(systolic: "12", diastolic: "8")) else {
            return XCTFail("out-of-range values must not block")
        }
        XCTAssertEqual(readings.bloodPressure, BloodPressure(systolic: 12, diastolic: 8))
        XCTAssertEqual(warnings, [
            .outOfRange(field: .systolic, typed: "12"),
            .outOfRange(field: .diastolic, typed: "8")
        ])
    }

    func testRangeEdgesAreInclusive() {
        let edges: [(RawReadings, Bool)] = [
            (RawReadings(systolic: "70", diastolic: "40"), false),
            (RawReadings(systolic: "220", diastolic: "130"), false),
            (RawReadings(systolic: "221", diastolic: "100"), true),
            (RawReadings(systolic: "100", diastolic: "39"), true),
            (RawReadings(pulse: "35"), false), (RawReadings(pulse: "34"), true),
            (RawReadings(pulse: "180"), false), (RawReadings(pulse: "181"), true),
            (RawReadings(weight: "80"), false), (RawReadings(weight: "79.9"), true),
            (RawReadings(weight: "400"), false), (RawReadings(weight: "400.1"), true),
            (RawReadings(glucose: "40"), false), (RawReadings(glucose: "39"), true),
            (RawReadings(glucose: "400"), false), (RawReadings(glucose: "401"), true)
        ]
        for (raw, shouldWarn) in edges {
            guard case .ok(_, let warnings) = Validator.validate(raw) else { return XCTFail("blocked: \(raw)") }
            XCTAssertEqual(!warnings.isEmpty, shouldWarn, "\(raw)")
        }
    }

    func testSystolicMustBeAboveDiastolic() {
        guard case .ok(_, let swapped) = Validator.validate(RawReadings(systolic: "80", diastolic: "120")) else { return XCTFail() }
        XCTAssertEqual(swapped, [.systolicNotAboveDiastolic(systolic: 80, diastolic: 120)])
        guard case .ok(_, let equal) = Validator.validate(RawReadings(systolic: "90", diastolic: "90")) else { return XCTFail() }
        XCTAssertEqual(equal, [.systolicNotAboveDiastolic(systolic: 90, diastolic: 90)])
    }

    func testWeightParsing() {
        XCTAssertEqual(Validator.validate(RawReadings(weight: "182,4")), .ok(Readings(weight: 182.4), warnings: []))
        XCTAssertEqual(Validator.validate(RawReadings(weight: "182.")), .ok(Readings(weight: 182), warnings: []))
        XCTAssertEqual(Validator.validate(RawReadings(weight: "1.8.2")), .blocked(.notANumber(.weight)))
        XCTAssertEqual(Validator.validate(RawReadings(weight: ".5")), .blocked(.notANumber(.weight)))
    }

    func testWholeNumberFieldsRejectDecimalsAndLetters() {
        XCTAssertEqual(Validator.validate(RawReadings(pulse: "6.4")), .blocked(.notANumber(.pulse)))
        XCTAssertEqual(Validator.validate(RawReadings(glucose: "abc")), .blocked(.notANumber(.glucose)))
        XCTAssertEqual(Validator.validate(RawReadings(pulse: "0")), .blocked(.notANumber(.pulse)))
    }

    func testSanitize() {
        XCTAssertEqual(FieldInput.sanitize("12a34", for: .systolic), "123")
        XCTAssertEqual(FieldInput.sanitize("182.45", for: .weight), "182.4")
        XCTAssertEqual(FieldInput.sanitize("182,4", for: .weight), "182.4")
        XCTAssertEqual(FieldInput.sanitize("1824", for: .weight), "182")
        XCTAssertEqual(FieldInput.sanitize(".5", for: .weight), "5")
        XCTAssertEqual(FieldInput.sanitize("18.2.4", for: .weight), "18.2")
    }

    func testAutoAdvanceOnlyWhenNoFurtherDigitMakesSense() {
        XCTAssertFalse(FieldInput.isComplete("1", for: .systolic))
        XCTAssertFalse(FieldInput.isComplete("12", for: .systolic))
        XCTAssertTrue(FieldInput.isComplete("128", for: .systolic))
        XCTAssertTrue(FieldInput.isComplete("95", for: .systolic))
        XCTAssertFalse(FieldInput.isComplete("10", for: .diastolic))
        XCTAssertTrue(FieldInput.isComplete("76", for: .diastolic))
        XCTAssertTrue(FieldInput.isComplete("105", for: .diastolic))
        XCTAssertFalse(FieldInput.isComplete("21", for: .pulse))
        XCTAssertTrue(FieldInput.isComplete("64", for: .pulse))
        XCTAssertFalse(FieldInput.isComplete("182", for: .weight))
        XCTAssertFalse(FieldInput.isComplete("182.", for: .weight))
        XCTAssertTrue(FieldInput.isComplete("182.4", for: .weight))
        XCTAssertFalse(FieldInput.isComplete("95", for: .glucose))
        XCTAssertTrue(FieldInput.isComplete("104", for: .glucose))
        XCTAssertFalse(FieldInput.isComplete("", for: .glucose))
    }

    func testRawReadingsRoundTripFromReadings() {
        let readings = Readings(bloodPressure: BloodPressure(systolic: 128, diastolic: 76), pulse: 64, weight: 182.4, glucose: 104)
        XCTAssertEqual(Validator.validate(RawReadings(readings)), .ok(readings, warnings: []))
    }
}
