import Foundation

struct Authorization: Equatable {
    let status: String
    let accuracy: String?
}

struct Fix {
    struct Source {
        let simulated: Bool
        let accessory: Bool
    }

    let coordinate: Coordinate
    let horizontalAccuracy: Double
    let verticalAccuracy: Double
    let altitude: Double
    let speed: Double
    let course: Double
    let timestamp: Date
    let coordinateIsValid: Bool
    let source: Source?

    var horizontalIsValid: Bool { horizontalAccuracy.isFinite && horizontalAccuracy >= 0 }
    var verticalIsValid: Bool { verticalAccuracy.isFinite && verticalAccuracy >= 0 }
    var isValid: Bool { coordinateIsValid && coordinate.isValid && horizontalIsValid }

    func isFresh(at callback: Date) -> Bool {
        let age = callback.timeIntervalSince(timestamp)
        return age >= 0 && age <= Study.freshSeconds
    }
}

struct DiagnosticRecord: Encodable {
    let sessionID: UUID
    let trial: Int?
    let phase: String
    let event: String
    let callbackUTC: Date
    let elapsed: TimeInterval
    let trialElapsed: TimeInterval?
    let sampleIndex: Int?
    let authorization: Authorization
    var fix: Fix? = nil
    var callbackIndex: Int? = nil
    var callbackInterval: TimeInterval? = nil
    var duplicateTimestamp: Bool? = nil
    var physicalDistance: Double? = nil
    var targetDistance: Double? = nil
    var withinPhaseWindow: Bool? = nil
    var startedLocationUpdates: Bool? = nil
    var stableFixes: Int? = nil
    var reachedTarget: Bool? = nil
    var reason: String? = nil
    var hostReference: String? = nil
    var error: RecordedError? = nil
    var setup: SessionSetup? = nil

    struct RecordedError: Encodable {
        let domain: String
        let code: Int
    }

    struct SessionSetup: Encodable {
        let deviceAlias: String
        let hardwareModel: String
        let osVersion: String
        let appVersion: String
        let appBuild: String
        let bridgeArtifact: String?
        let driverVersion: String?
        let connection: String
        let developerImage: String?
        let conditions: String?
        let physicalReference: Coordinate?
        let physicalReferenceKind: String?
        let target: Coordinate?
        var radiusMeters = Study.radiusMeters
        var maxAgeSeconds = Study.freshSeconds
        var stableFixes = Study.stableFixes
        var desiredAccuracy = "best"
        var distanceFilter = "none"
    }

    private enum Key: String, CodingKey {
        case schemaVersion, sessionID = "session_id", trialID = "trial_id", phase, event
        case callbackUTC = "callback_utc", elapsed = "monotonic_session_seconds"
        case trialElapsed = "monotonic_trial_seconds", sampleIndex, callbackIndex
        case callbackInterval = "callback_interval_seconds"
        case latitude, longitude, horizontalAccuracy, verticalAccuracy, altitude, speed, course, timestamp
        case sourceInformationAvailable, isSimulatedBySoftware, isProducedByAccessory
        case authorizationStatus, accuracyAuthorization
        case coordinateValid, horizontalAccuracyValid, verticalAccuracyValid, altitudeValid, speedValid, courseValid
        case fixValid, fixFresh, fixAgeSeconds, duplicateTimestamp, physicalDistanceMeters, targetDistanceMeters
        case withinPhaseWindow, startedLocationUpdates, stableFixes, reachedTarget, reason, hostReference, error, setup
    }

    func encode(to encoder: Encoder) throws {
        func finite(_ value: Double?) -> Double? {
            guard let value, value.isFinite else { return nil }
            return value
        }

        var row = encoder.container(keyedBy: Key.self)
        try row.encode(1, forKey: .schemaVersion)
        try row.encode(sessionID, forKey: .sessionID)
        try row.encode(trial, forKey: .trialID)
        try row.encode(phase, forKey: .phase)
        try row.encode(event, forKey: .event)
        try row.encode(callbackUTC, forKey: .callbackUTC)
        try row.encode(elapsed, forKey: .elapsed)
        try row.encode(trialElapsed, forKey: .trialElapsed)
        try row.encode(sampleIndex, forKey: .sampleIndex)
        try row.encode(authorization.status, forKey: .authorizationStatus)
        try row.encode(authorization.accuracy, forKey: .accuracyAuthorization)

        try row.encode(finite(fix?.coordinate.latitude), forKey: .latitude)
        try row.encode(finite(fix?.coordinate.longitude), forKey: .longitude)
        try row.encode(finite(fix?.horizontalAccuracy), forKey: .horizontalAccuracy)
        try row.encode(finite(fix?.verticalAccuracy), forKey: .verticalAccuracy)
        try row.encode(finite(fix?.altitude), forKey: .altitude)
        try row.encode(finite(fix?.speed), forKey: .speed)
        try row.encode(finite(fix?.course), forKey: .course)
        try row.encode(fix?.timestamp, forKey: .timestamp)
        try row.encode(fix.map { $0.source != nil }, forKey: .sourceInformationAvailable)
        try row.encode(fix?.source?.simulated, forKey: .isSimulatedBySoftware)
        try row.encode(fix?.source?.accessory, forKey: .isProducedByAccessory)

        try row.encodeIfPresent(callbackIndex, forKey: .callbackIndex)
        try row.encodeIfPresent(callbackInterval, forKey: .callbackInterval)
        try row.encodeIfPresent(fix.map { $0.coordinateIsValid && $0.coordinate.isValid }, forKey: .coordinateValid)
        try row.encodeIfPresent(fix?.horizontalIsValid, forKey: .horizontalAccuracyValid)
        try row.encodeIfPresent(fix?.verticalIsValid, forKey: .verticalAccuracyValid)
        try row.encodeIfPresent(fix.map { $0.verticalIsValid && $0.altitude.isFinite }, forKey: .altitudeValid)
        try row.encodeIfPresent(fix.map { $0.speed.isFinite && $0.speed >= 0 }, forKey: .speedValid)
        try row.encodeIfPresent(fix.map { $0.course.isFinite && (0..<360).contains($0.course) }, forKey: .courseValid)
        try row.encodeIfPresent(fix?.isValid, forKey: .fixValid)
        try row.encodeIfPresent(fix?.isFresh(at: callbackUTC), forKey: .fixFresh)
        try row.encodeIfPresent(finite(fix.map { callbackUTC.timeIntervalSince($0.timestamp) }), forKey: .fixAgeSeconds)
        try row.encodeIfPresent(duplicateTimestamp, forKey: .duplicateTimestamp)
        try row.encodeIfPresent(physicalDistance, forKey: .physicalDistanceMeters)
        try row.encodeIfPresent(targetDistance, forKey: .targetDistanceMeters)
        try row.encodeIfPresent(withinPhaseWindow, forKey: .withinPhaseWindow)
        try row.encodeIfPresent(startedLocationUpdates, forKey: .startedLocationUpdates)
        try row.encodeIfPresent(stableFixes, forKey: .stableFixes)
        try row.encodeIfPresent(reachedTarget, forKey: .reachedTarget)
        try row.encodeIfPresent(reason, forKey: .reason)
        try row.encodeIfPresent(hostReference, forKey: .hostReference)
        try row.encodeIfPresent(error, forKey: .error)
        try row.encodeIfPresent(setup, forKey: .setup)
    }
}

struct JSONLinesEncoder {
    private let encoder: JSONEncoder

    init() {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, nested in
            var value = nested.singleValueContainer()
            try value.encode(formatter.string(from: date))
        }
        self.encoder = encoder
    }

    func encode(_ record: DiagnosticRecord) throws -> Data {
        var bytes = try encoder.encode(record)
        bytes.append(0x0A)
        return bytes
    }
}
