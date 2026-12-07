@preconcurrency import CoreLocation
import Darwin
import Foundation
import SwiftUI

enum CaptureMode: String, CaseIterable, Identifiable {
    case cycles = "Tiga siklus"
    case permission = "Kontrol izin"
    var id: Self { self }
}

@MainActor
final class LocationRecorder: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var authorization: Authorization
    @Published private(set) var study: Study?
    @Published private(set) var isRecording = false
    @Published private(set) var secondsRemaining = 0
    @Published private(set) var canMarkSet = false
    @Published private(set) var canMarkClear = false
    @Published private(set) var lastFix: Fix?
    @Published private(set) var samples = 0
    @Published private(set) var completedCycles = 0
    @Published private(set) var observedCycles = 0
    @Published private(set) var phaseCallbacks = 0
    @Published private(set) var captures: [CaptureFile] = []
    @Published private(set) var endMessage: String?
    @Published private(set) var exportedName: String?
    @Published var issue: String?

    private let manager = CLLocationManager()
    private var sessionID = UUID()
    private var startUptime: TimeInterval = 0
    private var updating = false
    private var updatesStarted: TimeInterval?
    private var firstCallback: TimeInterval?
    private var timeoutLogged = false
    private var previousCallback: TimeInterval?
    private var trialCallbackIndex = 0
    private var trialSampleIndex = 0
    private var seenTimestamps = Set<Date>()
    private var journal: LocalJournal?
    private var ticker: Task<Void, Never>?

    override init() {
        authorization = Authorization(status: "not_determined", accuracy: nil)
        super.init()
        authorization = Self.snapshot(manager)
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.delegate = self
        refreshCaptures()
    }

    var hasPermission: Bool {
        authorization.status == "authorized_when_in_use" || authorization.status == "authorized_always"
    }

    static var hardwareModel: String {
        var size = 0
        guard sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
        var bytes = [CChar](repeating: 0, count: size)
        let status = bytes.withUnsafeMutableBufferPointer {
            sysctlbyname("hw.machine", $0.baseAddress, &size, nil, 0)
        }
        return status == 0 ? String(cString: bytes) : "unknown"
    }

    func requestPermission() {
        guard manager.authorizationStatus == .notDetermined else { return }
        if isRecording {
            _ = save(record("permission_requested"), flush: true)
        }
        manager.requestWhenInUseAuthorization()
    }

    func start(study: Study?, setup: DiagnosticRecord.SessionSetup) {
        guard !isRecording else { return }
        authorization = Self.snapshot(manager)
        guard study == nil || hasPermission else {
            issue = "Izinkan akses lokasi sebelum memulai tiga siklus."
            return
        }
        do {
            let newID = UUID()
            journal = try LocalJournal(sessionID: newID)
            sessionID = newID
        } catch {
            issue = "Rekaman tidak dapat dibuat. \(error.localizedDescription)"
            return
        }
        self.study = study
        startUptime = ProcessInfo.processInfo.systemUptime
        samples = 0
        completedCycles = 0
        observedCycles = 0
        lastFix = nil
        endMessage = nil
        exportedName = nil
        isRecording = true
        resetTrialCounters()
        resetPhaseCounters()
        var start = record("session_start")
        start.setup = setup
        guard save(start, flush: true), save(record("authorization"), flush: true) else { return }
        if study != nil, !save(record("phase_start"), flush: true) { return }
        syncLocationUpdates()
        guard isRecording else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
                self?.evaluateProgress()
            }
        }
        evaluateProgress()
    }

    func markSet(hostReference: String?) {
        let now = elapsed
        guard isRecording, var study else { return }
        let physicalObserved = study.isStable(at: now)
        guard study.markSet(at: now) else { return }
        self.study = study
        resetPhaseCounters()
        var marker = record("set_marker", elapsed: now)
        marker.reason = physicalObserved ? "pre_set_physical_observed" : "pre_set_physical_not_observed"
        marker.hostReference = hostReference
        guard save(marker, flush: true) else { return }
        evaluateProgress()
    }

    func markClear(hostReference: String?) {
        let now = elapsed
        guard isRecording, var study, study.markClear(at: now) else { return }
        self.study = study
        resetPhaseCounters()
        var marker = record("clear_marker", elapsed: now)
        marker.hostReference = hostReference
        guard save(marker, flush: true) else { return }
        evaluateProgress()
    }

    func stop() {
        let reason = switch study?.phase {
        case .recovery: "recovery_unresolved"
        case nil: "permission_control_finished"
        default: "operator_stopped"
        }
        end(reason: reason)
    }

    func enteredBackground() {
        guard isRecording else { return }
        end(reason: "app_backgrounded")
    }

    func refreshCaptures() {
        do {
            captures = try LocalJournal.savedCaptures()
        } catch {
            issue = "Daftar rekaman tidak dapat dibuka. \(error.localizedDescription)"
        }
    }

    func export(_ capture: CaptureFile) {
        guard !isRecording else { return }
        do {
            exportedName = try LocalJournal.export(capture).lastPathComponent
        } catch {
            issue = "Ekspor lokal gagal. \(error.localizedDescription)"
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { applyAuthorization() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated { capture(locations) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { capture(error: error as NSError) }
    }

    private var elapsed: TimeInterval {
        max(0, ProcessInfo.processInfo.systemUptime - startUptime)
    }

    private func applyAuthorization() {
        let previous = authorization
        authorization = Self.snapshot(manager)
        guard isRecording else { return }
        guard save(record("authorization"), flush: true) else { return }
        if study != nil && (!hasPermission || previous.accuracy != authorization.accuracy) {
            end(reason: "authorization_changed")
        } else {
            syncLocationUpdates()
        }
    }

    private func syncLocationUpdates() {
        let shouldUpdate = isRecording && hasPermission
        guard shouldUpdate != updating else { return }
        updating = shouldUpdate
        if shouldUpdate {
            let now = elapsed
            updatesStarted = now
            var start = record("location_updates_started", elapsed: now)
            start.startedLocationUpdates = true
            guard save(start, flush: true) else { return }
            manager.startUpdatingLocation()
        } else {
            updatesStarted = nil
            manager.stopUpdatingLocation()
        }
    }

    private func capture(_ locations: [CLLocation]) {
        guard isRecording, updating, !locations.isEmpty else { return }
        let callback = Date()
        let now = elapsed
        guard checkTimeout(at: now) else { return }
        if firstCallback == nil { firstCallback = now }
        phaseCallbacks += 1
        trialCallbackIndex += 1
        let interval = previousCallback.map { now - $0 }
        previousCallback = now
        var currentStudy = study

        for (index, location) in locations.enumerated() {
            let fix = Self.readFix(location)
            trialSampleIndex += 1
            let age = callback.timeIntervalSince(fix.timestamp)
            var row = record("fix", at: callback, elapsed: now, sampleIndex: trialSampleIndex)
            row.fix = fix
            row.callbackIndex = trialCallbackIndex
            if index == 0 { row.callbackInterval = interval }
            row.duplicateTimestamp = !seenTimestamps.insert(fix.timestamp).inserted
            row.withinPhaseWindow = currentStudy.map { age >= 0 && now - age >= $0.phaseStart }

            if let currentStudy, fix.coordinateIsValid, fix.coordinate.isValid {
                row.physicalDistance = fix.coordinate.distance(to: currentStudy.physical)
                row.targetDistance = fix.coordinate.distance(to: currentStudy.target)
            }
            currentStudy?.observe(fix, callback: callback, elapsed: now)
            row.stableFixes = currentStudy?.streak
            row.reachedTarget = currentStudy?.reachedTarget
            guard save(row) else { return }
            samples += 1
            lastFix = fix
        }
        study = currentStudy
        evaluateProgress()
    }

    private func capture(error: NSError) {
        guard isRecording else { return }
        var row = record("error")
        row.error = DiagnosticRecord.RecordedError(domain: error.domain, code: error.code)
        guard save(row, flush: true) else { return }
        if error.domain == kCLErrorDomain && error.code == CLError.Code.denied.rawValue {
            applyAuthorization()
        }
    }

    private func evaluateProgress() {
        guard isRecording else { return }
        let now = elapsed
        guard checkTimeout(at: now) else { return }
        guard var study else { return }

        let baselineObserved = study.isStable(at: now)
        if study.advanceBaseline(at: now) {
            self.study = study
            resetPhaseCounters()
            var row = record("phase_start", elapsed: now)
            row.reason = baselineObserved ? "baseline_physical_observed" : "baseline_physical_not_observed"
            guard save(row, flush: true) else { return }
        } else {
            let targetObserved = study.reachedTarget
            if study.finishRecovery(at: now) {
                var row = record("trial_complete", elapsed: now)
                row.reachedTarget = targetObserved
                row.reason = targetObserved ? "target_and_recovery_observed" : "target_not_observed_recovery_observed"
                guard save(row, flush: true) else { return }
                completedCycles += 1
                if targetObserved { observedCycles += 1 }
                self.study = study
                if study.phase == .completed {
                    end(reason: "three_cycles_completed")
                    return
                }
                resetTrialCounters()
                resetPhaseCounters()
                guard save(record("phase_start", elapsed: now), flush: true) else { return }
            }
        }

        secondsRemaining = Int(ceil(study.minimumTimeRemaining(at: now)))
        canMarkSet = study.canMarkSet(at: now)
        canMarkClear = study.canMarkClear(at: now)
    }

    private func checkTimeout(at now: TimeInterval) -> Bool {
        guard !timeoutLogged, firstCallback == nil, let updatesStarted,
              study?.phase.hasCallbackDeadline != false else { return true }
        let start = max(updatesStarted, study?.phaseStart ?? 0)
        guard now - start >= 60 else { return true }
        timeoutLogged = true
        var row = record("timeout", elapsed: now)
        row.reason = "no_callback_in_60_seconds"
        return save(row, flush: true)
    }

    private func resetTrialCounters() {
        trialSampleIndex = 0
        trialCallbackIndex = 0
        previousCallback = nil
        seenTimestamps.removeAll(keepingCapacity: true)
    }

    private func resetPhaseCounters() {
        firstCallback = nil
        timeoutLogged = false
        phaseCallbacks = 0
    }

    private func record(
        _ event: String, at date: Date = Date(), elapsed: TimeInterval? = nil, sampleIndex: Int? = nil
    ) -> DiagnosticRecord {
        let now = elapsed ?? self.elapsed
        return DiagnosticRecord(
            sessionID: sessionID, trial: study?.cycle, phase: study?.phase.rawValue ?? "permission_control",
            event: event, callbackUTC: date, elapsed: now, trialElapsed: study.map { now - $0.trialStart },
            sampleIndex: sampleIndex, authorization: authorization
        )
    }

    @discardableResult
    private func save(_ record: DiagnosticRecord, flush: Bool = false) -> Bool {
        guard let journal else { return false }
        do {
            try journal.append(record, flush: flush)
            return true
        } catch {
            halt()
            issue = "Gagal menulis JSONL. Bagian rekaman yang sudah tersimpan tetap tersedia. \(error.localizedDescription)"
            return false
        }
    }

    private func end(reason: String) {
        guard isRecording else { return }
        var row = record("session_end")
        row.reason = reason
        row.reachedTarget = study?.reachedTarget
        guard save(row, flush: true) else { return }
        halt()
        endMessage = switch reason {
        case "three_cycles_completed": "Tiga siklus selesai."
        case "permission_control_finished": "Kontrol izin selesai."
        case "recovery_unresolved": "Rekaman dihentikan sebelum pemulihan lokasi fisik terukur."
        case "app_backgrounded": "Rekaman dihentikan saat aplikasi masuk latar belakang."
        case "authorization_changed": "Rekaman dihentikan karena izin berubah."
        default: "Rekaman dihentikan sebelum tiga siklus selesai."
        }
    }

    private func halt() {
        isRecording = false
        ticker?.cancel()
        ticker = nil
        syncLocationUpdates()
        do {
            try journal?.close()
        } catch {
            issue = "Berkas rekaman tidak dapat ditutup dengan bersih. \(error.localizedDescription)"
        }
        journal = nil
        refreshCaptures()
    }

    private static func snapshot(_ manager: CLLocationManager) -> Authorization {
        let status: String
        let accuracy: String?
        switch manager.authorizationStatus {
        case .notDetermined: status = "not_determined"
        case .restricted: status = "restricted"
        case .denied: status = "denied"
        case .authorizedWhenInUse: status = "authorized_when_in_use"
        case .authorizedAlways: status = "authorized_always"
        @unknown default: status = "unknown"
        }
        if status == "authorized_when_in_use" || status == "authorized_always" {
            switch manager.accuracyAuthorization {
            case .fullAccuracy: accuracy = "full"
            case .reducedAccuracy: accuracy = "reduced"
            @unknown default: accuracy = nil
            }
        } else {
            accuracy = nil
        }
        return Authorization(status: status, accuracy: accuracy)
    }

    private static func readFix(_ location: CLLocation) -> Fix {
        Fix(
            coordinate: Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude),
            horizontalAccuracy: location.horizontalAccuracy, verticalAccuracy: location.verticalAccuracy,
            altitude: location.altitude, speed: location.speed, course: location.course,
            timestamp: location.timestamp, coordinateIsValid: CLLocationCoordinate2DIsValid(location.coordinate),
            source: location.sourceInformation.map {
                Fix.Source(simulated: $0.isSimulatedBySoftware, accessory: $0.isProducedByAccessory)
            }
        )
    }
}

struct GeoBridgeDeviceSummary: Codable, Identifiable, Hashable {
    let udid: String
    let deviceName: String
    let userLabel: String?
    var id: String { udid }

    enum CodingKeys: String, CodingKey {
        case udid
        case deviceName = "device_name"
        case userLabel = "user_label"
    }

    var displayName: String {
        if let userLabel, !userLabel.isEmpty { return userLabel }
        return deviceName
    }
}

@MainActor
final class GeoBridgeReporter: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: "gb_server_url") }
    }
    @Published var email: String {
        didSet { UserDefaults.standard.set(email, forKey: "gb_email") }
    }
    @Published var selectedUdid: String {
        didSet { UserDefaults.standard.set(selectedUdid, forKey: "gb_selected_udid") }
    }
    @Published private(set) var token: String
    @Published private(set) var devices: [GeoBridgeDeviceSummary] = []
    @Published private(set) var isSyncEnabled = false
    @Published private(set) var isBusy = false
    @Published private(set) var statusText = "Belum login"
    @Published private(set) var lastReportedText: String?

    private let manager = CLLocationManager()
    private var lastSentAt: Date?

    override init() {
        self.serverURL = UserDefaults.standard.string(forKey: "gb_server_url") ?? "https://geobridge.enoughs.app"
        self.email = UserDefaults.standard.string(forKey: "gb_email") ?? ""
        self.selectedUdid = UserDefaults.standard.string(forKey: "gb_selected_udid") ?? ""
        self.token = UserDefaults.standard.string(forKey: "gb_access_token") ?? ""
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
        manager.delegate = self
        if !token.isEmpty {
            statusText = "Terhubung"
            Task { await refreshDevices() }
        }
    }

    var isLoggedIn: Bool { !token.isEmpty }

    func login(password: String) async {
        let base = serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/v1/auth/login") else {
            statusText = "URL server tidak valid"
            return
        }
        isBusy = true
        defer { isBusy = false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = ["email": email.trimmingCharacters(in: .whitespacesAndNewlines), "password": password]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let accessToken = json["access_token"] as? String else {
                statusText = "Login gagal — periksa email & password"
                return
            }
            token = accessToken
            UserDefaults.standard.set(accessToken, forKey: "gb_access_token")
            statusText = "Login berhasil"
            await refreshDevices()
        } catch {
            statusText = "Gagal terhubung: \(error.localizedDescription)"
        }
    }

    func logout() {
        setSyncEnabled(false)
        token = ""
        devices = []
        UserDefaults.standard.removeObject(forKey: "gb_access_token")
        statusText = "Logout"
    }

    func refreshDevices() async {
        guard !token.isEmpty else { return }
        let base = serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/v1/devices") else { return }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return }
            let decoded = try JSONDecoder().decode([GeoBridgeDeviceSummary].self, from: data)
            devices = decoded
            if selectedUdid.isEmpty || !decoded.contains(where: { $0.udid == selectedUdid }) {
                selectedUdid = decoded.first?.udid ?? ""
            }
        } catch {
            statusText = "Gagal memuat perangkat"
        }
    }

    func setSyncEnabled(_ enabled: Bool) {
        isSyncEnabled = enabled
        if enabled {
            if manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            }
            manager.startUpdatingLocation()
            statusText = "Mengirim GPS fisik..."
        } else {
            manager.stopUpdatingLocation()
            if isLoggedIn { statusText = "Terhubung (Sync nonaktif)" }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        Task { @MainActor in
            await pushPhysicalFix(latest)
        }
    }

    private func pushPhysicalFix(_ location: CLLocation) async {
        guard isSyncEnabled, isLoggedIn, !selectedUdid.isEmpty else { return }
        if location.sourceInformation?.isSimulatedBySoftware == true {
            statusText = "Simulasi aktif — pause kirim GPS fisik"
            return
        }
        let now = Date()
        if let lastSentAt, now.timeIntervalSince(lastSentAt) < 4.0 { return }
        lastSentAt = now

        let base = serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/api/v1/devices/\(selectedUdid)/physical-location") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let payload: [String: Any] = [
            "latitude": location.coordinate.latitude,
            "longitude": location.coordinate.longitude,
            "horizontal_accuracy": location.horizontalAccuracy,
            "is_simulated_by_software": location.sourceInformation?.isSimulatedBySoftware ?? false,
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                lastReportedText = String(format: "%.5f, %.5f", location.coordinate.latitude, location.coordinate.longitude)
                statusText = "GPS fisik terkirim"
            }
        } catch {
            statusText = "Gagal kirim: \(error.localizedDescription)"
        }
    }
}
