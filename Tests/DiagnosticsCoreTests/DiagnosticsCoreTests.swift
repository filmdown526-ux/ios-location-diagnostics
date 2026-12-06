import Foundation
import XCTest
@testable import DiagnosticsCore

final class DiagnosticsCoreTests: XCTestCase {
    private let physical = Coordinate(latitude: 0, longitude: 0)
    private let target = Coordinate(latitude: 0, longitude: 1)

    func testThreeCyclesRequireFreshRecoveryBeforeAdvancing() throws {
        var study = try Study(physical: physical, target: target)
        var time = 0.0

        for cycle in 1...3 {
            XCTAssertEqual(study.cycle, cycle)
            XCTAssertEqual(study.phase, .baseline)
            observeThree(physical, endingAt: time + 120, study: &study)
            XCTAssertTrue(study.advanceBaseline(at: time + 120))
            XCTAssertFalse(study.markSet(at: time + 149))
            observeThree(physical, endingAt: time + 150, study: &study)
            XCTAssertTrue(study.markSet(at: time + 150))
            XCTAssertFalse(study.markClear(at: time + 269))
            observeThree(target, endingAt: time + 269, study: &study)
            XCTAssertTrue(study.reachedTarget)
            XCTAssertTrue(study.markClear(at: time + 270))
            observeThree(target, endingAt: time + 390, study: &study)
            XCTAssertFalse(study.finishRecovery(at: time + 390))
            observeThree(physical, endingAt: time + 395, study: &study)
            XCTAssertTrue(study.finishRecovery(at: time + 395))
            time += 395
        }
        XCTAssertEqual(study.phase, .completed)
    }

    func testStaleAndRepeatedTimestampsCannotEstablishRecovery() throws {
        var study = try Study(physical: physical, target: target)
        observeThree(physical, endingAt: 120, study: &study)
        XCTAssertTrue(study.advanceBaseline(at: 120))
        observeThree(physical, endingAt: 150, study: &study)
        XCTAssertTrue(study.markSet(at: 150))
        XCTAssertTrue(study.markClear(at: 270))

        for second in 388...390 {
            let time = Double(second)
            study.observe(fix(at: 385), callback: date(time), elapsed: time)
        }
        XCTAssertFalse(study.finishRecovery(at: 390))

        observeThree(physical, endingAt: 394, study: &study)
        XCTAssertFalse(study.finishRecovery(at: 405))
        observeThree(physical, endingAt: 407, study: &study)
        XCTAssertTrue(study.finishRecovery(at: 407))
    }

    func testReducedAccuracyRunCanObserveSetWithoutAStableBaseline() throws {
        var study = try Study(physical: physical, target: target)
        XCTAssertFalse(study.advanceBaseline(at: 119))
        XCTAssertTrue(study.advanceBaseline(at: 120))
        XCTAssertFalse(study.isStable(at: 150))
        XCTAssertTrue(study.markSet(at: 150))
        XCTAssertTrue(study.markClear(at: 270))
        XCTAssertFalse(study.finishRecovery(at: 390))
        XCTAssertEqual(study.cycle, 1)
    }

    func testJSONLEncodesMissingSourceAndRetainsInvalidFiniteMeasurements() throws {
        let sample = Fix(
            coordinate: physical, horizontalAccuracy: .nan, verticalAccuracy: -1,
            altitude: .infinity, speed: -1, course: -1, timestamp: date(1.2),
            coordinateIsValid: true, source: nil
        )
        let record = DiagnosticRecord(
            sessionID: UUID(), trial: 1, phase: "baseline", event: "fix",
            callbackUTC: date(2), elapsed: 1, trialElapsed: 1, sampleIndex: 1,
            authorization: Authorization(status: "authorized_when_in_use", accuracy: "full"),
            fix: sample
        )
        let line = try JSONLinesEncoder().encode(record)
        XCTAssertEqual(line.last, 10)
        XCTAssertEqual(line.filter { $0 == 10 }.count, 1)
        let row = try XCTUnwrap(JSONSerialization.jsonObject(with: line) as? [String: Any])
        XCTAssertTrue(row["horizontal_accuracy"] is NSNull)
        XCTAssertTrue(row["altitude"] is NSNull)
        XCTAssertEqual(row["vertical_accuracy"] as? Double, -1)
        XCTAssertEqual(row["speed"] as? Double, -1)
        XCTAssertEqual(row["course_valid"] as? Bool, false)
        XCTAssertEqual(row["source_information_available"] as? Bool, false)
        XCTAssertTrue(row["is_simulated_by_software"] is NSNull)
        XCTAssertEqual(row["timestamp"] as? String, "1970-01-01T00:00:01.200Z")
    }

    func testAuthorizationRecordDoesNotInventSourceFlags() throws {
        let record = DiagnosticRecord(
            sessionID: UUID(), trial: nil, phase: "permission_control", event: "authorization",
            callbackUTC: date(0), elapsed: 0, trialElapsed: nil, sampleIndex: nil,
            authorization: Authorization(status: "denied", accuracy: nil)
        )
        let row = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONLinesEncoder().encode(record)) as? [String: Any]
        )
        XCTAssertEqual(row["authorization_status"] as? String, "denied")
        XCTAssertTrue(row["accuracy_authorization"] is NSNull)
        XCTAssertTrue(row["source_information_available"] is NSNull)
        XCTAssertTrue(row["is_produced_by_accessory"] is NSNull)
        XCTAssertTrue(row["latitude"] is NSNull)
    }

    func testRejectsOverlappingReferenceAreas() {
        XCTAssertThrowsError(try Study(physical: physical, target: physical))
    }

    private func observeThree(_ coordinate: Coordinate, endingAt end: Double, study: inout Study) {
        for step in 0...2 {
            let time = end - 2 + Double(step)
            study.observe(fix(at: time, coordinate: coordinate), callback: date(time), elapsed: time)
        }
    }

    private func fix(at time: Double, coordinate: Coordinate? = nil) -> Fix {
        Fix(
            coordinate: coordinate ?? physical, horizontalAccuracy: 5, verticalAccuracy: 6,
            altitude: 12, speed: 0, course: 45, timestamp: date(time),
            coordinateIsValid: true, source: nil
        )
    }

    private func date(_ offset: Double) -> Date {
        Date(timeIntervalSince1970: offset)
    }
}
