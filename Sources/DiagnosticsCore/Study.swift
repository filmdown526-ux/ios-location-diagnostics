import Foundation

struct Coordinate: Encodable, Equatable {
    var latitude: Double
    var longitude: Double

    var isValid: Bool {
        latitude.isFinite && longitude.isFinite
            && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    func distance(to other: Coordinate) -> Double {
        let radians = Double.pi / 180
        let latitudeDistance = (other.latitude - latitude) * radians
        let longitudeDistance = (other.longitude - longitude) * radians
        let a = pow(sin(latitudeDistance / 2), 2)
            + cos(latitude * radians) * cos(other.latitude * radians) * pow(sin(longitudeDistance / 2), 2)
        return 2 * 6_371_008.8 * asin(sqrt(min(1, max(0, a))))
    }
}

struct Study {
    enum Phase: String {
        case baseline, preSet = "pre_set", simulation, recovery, completed

        var minimumSeconds: TimeInterval {
            self == .preSet ? 30 : 120
        }

        var hasCallbackDeadline: Bool {
            self == .baseline || self == .simulation || self == .recovery
        }
    }

    enum ConfigurationError: LocalizedError {
        case invalidCoordinates
        case overlappingAreas

        var errorDescription: String? {
            switch self {
            case .invalidCoordinates: "Masukkan latitude dan longitude yang valid."
            case .overlappingAreas: "Target dan referensi fisik harus berjarak lebih dari 60 meter."
            }
        }
    }

    static let cycleCount = 3
    static let radiusMeters = 30.0
    static let freshSeconds = 10.0
    static let stableFixes = 3

    let physical: Coordinate
    let target: Coordinate
    private(set) var phase: Phase = .baseline
    private(set) var cycle = 1
    private(set) var trialStart: TimeInterval = 0
    private(set) var phaseStart: TimeInterval = 0
    private(set) var reachedTarget = false
    private(set) var streak = 0
    private var latestTimestamp: Date?
    private var lastFreshFixAt: TimeInterval?

    init(physical: Coordinate, target: Coordinate) throws {
        guard physical.isValid && target.isValid else {
            throw ConfigurationError.invalidCoordinates
        }
        guard physical.distance(to: target) > Self.radiusMeters * 2 else {
            throw ConfigurationError.overlappingAreas
        }
        self.physical = physical
        self.target = target
    }

    func minimumTimeRemaining(at elapsed: TimeInterval) -> TimeInterval {
        max(0, phase.minimumSeconds - (elapsed - phaseStart))
    }

    func isStable(at elapsed: TimeInterval) -> Bool {
        guard let lastFreshFixAt else { return false }
        return streak >= Self.stableFixes && elapsed - lastFreshFixAt <= Self.freshSeconds
    }

    mutating func observe(_ fix: Fix, callback: Date, elapsed: TimeInterval) {
        guard phase != .completed else { return }
        let age = callback.timeIntervalSince(fix.timestamp)
        guard age.isFinite, age >= 0 else {
            streak = 0
            lastFreshFixAt = nil
            return
        }
        if let latestTimestamp, fix.timestamp <= latestTimestamp { return }
        latestTimestamp = fix.timestamp
        let reference = phase == .simulation ? target : physical
        guard fix.isValid, age <= Self.freshSeconds, elapsed - age >= phaseStart,
              fix.coordinate.distance(to: reference) <= Self.radiusMeters else {
            streak = 0
            lastFreshFixAt = nil
            return
        }
        let estimatedFixTime = elapsed - age
        if let lastFreshFixAt, estimatedFixTime - lastFreshFixAt > Self.freshSeconds {
            streak = 0
        }
        lastFreshFixAt = estimatedFixTime
        streak = min(streak + 1, Self.stableFixes)
        if phase == .simulation && isStable(at: elapsed) {
            reachedTarget = true
        }
    }

    @discardableResult
    mutating func advanceBaseline(at elapsed: TimeInterval) -> Bool {
        guard phase == .baseline, minimumTimeRemaining(at: elapsed) == 0
        else { return false }
        enter(.preSet, at: elapsed)
        return true
    }

    func canMarkSet(at elapsed: TimeInterval) -> Bool {
        phase == .preSet && minimumTimeRemaining(at: elapsed) == 0
    }

    @discardableResult
    mutating func markSet(at elapsed: TimeInterval) -> Bool {
        guard canMarkSet(at: elapsed) else { return false }
        enter(.simulation, at: elapsed)
        return true
    }

    func canMarkClear(at elapsed: TimeInterval) -> Bool {
        phase == .simulation && minimumTimeRemaining(at: elapsed) == 0
    }

    @discardableResult
    mutating func markClear(at elapsed: TimeInterval) -> Bool {
        guard canMarkClear(at: elapsed) else { return false }
        enter(.recovery, at: elapsed)
        return true
    }

    @discardableResult
    mutating func finishRecovery(at elapsed: TimeInterval) -> Bool {
        guard phase == .recovery, minimumTimeRemaining(at: elapsed) == 0, isStable(at: elapsed)
        else { return false }
        if cycle == Self.cycleCount {
            enter(.completed, at: elapsed)
        } else {
            cycle += 1
            trialStart = elapsed
            reachedTarget = false
            enter(.baseline, at: elapsed)
        }
        return true
    }

    private mutating func enter(_ phase: Phase, at elapsed: TimeInterval) {
        self.phase = phase
        phaseStart = elapsed
        streak = 0
        latestTimestamp = nil
        lastFreshFixAt = nil
    }
}
