import Foundation
import SwiftUI
import UIKit

@MainActor
struct DiagnosticsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @StateObject private var recorder = LocationRecorder()
    @StateObject private var reporter = GeoBridgeReporter()
    @State private var gbPassword = ""
    @State private var mode = CaptureMode.cycles
    @State private var alias = ""
    @State private var bridgeArtifact = ""
    @State private var driverVersion = ""
    @State private var connection = "USB"
    @State private var developerImage = ""
    @State private var conditions = ""
    @State private var referenceKind = "Perkiraan"
    @State private var referenceLatitude = ""
    @State private var referenceLongitude = ""
    @State private var targetLatitude = ""
    @State private var targetLongitude = ""
    @State private var hostReference = ""

    var body: some View {
        NavigationStack {
            Form {
                permissionSection
                geoBridgeSection
                if recorder.isRecording {
                    progressSection
                    observationSection
                } else {
                    setupSection
                    if let message = recorder.endMessage {
                        Section("Hasil sesi") {
                            Text(message)
                            if recorder.study != nil {
                                LabeledContent("Siklus dengan pemulihan", value: "\(recorder.completedCycles) dari \(Study.cycleCount)")
                                LabeledContent("Target dan pemulihan terukur", value: "\(recorder.observedCycles) dari \(Study.cycleCount)")
                            }
                            Text("\(recorder.samples) fix tersimpan")
                                .foregroundStyle(.secondary)
                        }
                    }
                    exportSection
                }
                if let issue = recorder.issue {
                    Section {
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Diagnostik lokasi")
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { recorder.enteredBackground() }
                if phase == .active { recorder.refreshCaptures() }
            }
        }
    }

    private var geoBridgeSection: some View {
        Section("GeoBridge Live Sync") {
            TextField("URL Server", text: $reporter.serverURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            if !reporter.isLoggedIn {
                TextField("Email akun", text: $reporter.email)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.emailAddress)
                SecureField("Password", text: $gbPassword)
                Button("Login ke GeoBridge") {
                    let pw = gbPassword
                    Task { await reporter.login(password: pw) }
                }
                .disabled(reporter.isBusy || reporter.email.isEmpty || gbPassword.isEmpty)
            } else {
                if !reporter.devices.isEmpty {
                    Picker("Perangkat", selection: $reporter.selectedUdid) {
                        ForEach(reporter.devices) { dev in
                            Text(dev.displayName).tag(dev.udid)
                        }
                    }
                }
                Toggle("Kirim GPS Fisik ke GeoBridge", isOn: Binding(
                    get: { reporter.isSyncEnabled },
                    set: { reporter.setSyncEnabled($0) }
                ))
                .disabled(reporter.selectedUdid.isEmpty)
                if let last = reporter.lastReportedText {
                    LabeledContent("Koordinat terkirim", value: last)
                }
                Button("Logout", role: .destructive) {
                    reporter.logout()
                }
            }
            Text(reporter.statusText)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var permissionSection: some View {
        Section("Core Location") {
            LabeledContent("Izin", value: permissionLabel)
            LabeledContent("Akurasi izin", value: accuracyLabel)
            if recorder.authorization.status == "not_determined" {
                Button("Minta izin saat app digunakan", action: recorder.requestPermission)
            } else if !recorder.isRecording {
                Button("Buka pengaturan aplikasi") {
                    if let settings = URL(string: UIApplication.openSettingsURLString) {
                        openURL(settings)
                    }
                }
            }
        }
    }

    private var setupSection: some View {
        Section {
            Picker("Mode", selection: $mode) {
                ForEach(CaptureMode.allCases) { choice in
                    Text(choice.rawValue).tag(choice)
                }
            }
            TextField("Alias perangkat", text: $alias)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            LabeledContent("Model perangkat", value: LocationRecorder.hardwareModel)
            if mode == .cycles {
                coordinateFields(title: "Referensi fisik", latitude: $referenceLatitude, longitude: $referenceLongitude)
                Picker("Asal referensi", selection: $referenceKind) {
                    Text("Perkiraan").tag("Perkiraan")
                    Text("Pengukuran independen").tag("Pengukuran independen")
                }
                coordinateFields(title: "Target sintetis", latitude: $targetLatitude, longitude: $targetLongitude)
                Picker("Sambungan", selection: $connection) {
                    Text("USB").tag("USB")
                    Text("Wi-Fi").tag("Wi-Fi")
                    Text("Belum diketahui").tag("unknown")
                }
                TextField("ID atau SHA-256 paket bridge (opsional)", text: $bridgeArtifact)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Versi driver dan pmd3 (opsional)", text: $driverVersion)
                TextField("Status DDI (opsional)", text: $developerImage)
            }
            TextField("Kondisi lab (opsional)", text: $conditions, axis: .vertical)
                .lineLimit(2...4)
            Button(action: start) {
                Label("Mulai rekaman", systemImage: "record.circle")
            }
            .disabled(alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      || (mode == .cycles && !recorder.hasPermission))
        } header: {
            Text("Sesi baru")
        } footer: {
            Text(mode == .cycles
                 ? "Gunakan koordinat desimal. Pastikan simulasi sebelumnya sudah dihentikan."
                 : "Rekam status izin, perubahan izin, dan callback yang tersedia pada aplikasi ini.")
        }
    }

    private var progressSection: some View {
        Section {
            if let study = recorder.study {
                LabeledContent("Siklus", value: "\(study.cycle) dari \(Study.cycleCount)")
                Text(phaseTitle(study.phase))
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(phaseDetail(study))
                    .foregroundStyle(.secondary)
                if study.phase == .recovery && recorder.secondsRemaining == 0 {
                    Label("Pemulihan fisik belum terukur", systemImage: "location.magnifyingglass")
                        .foregroundStyle(.secondary)
                }
                if recorder.secondsRemaining > 0 {
                    LabeledContent("Waktu minimum tersisa") {
                        Text(Duration.seconds(recorder.secondsRemaining), format: .time(pattern: .minuteSecond))
                            .monospacedDigit()
                    }
                }
                if study.phase == .simulation || study.phase == .recovery {
                    LabeledContent("Target terukur", value: study.reachedTarget ? "Ya" : "Belum")
                }
                LabeledContent("Fix segar berturut-turut", value: "\(study.streak) dari \(Study.stableFixes)")
                if study.phase == .preSet || study.phase == .simulation {
                    TextField("Referensi log host (opsional)", text: $hostReference)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if study.phase == .preSet {
                    Button("Tandai set di host") {
                        recorder.markSet(hostReference: nonempty(hostReference))
                        hostReference = ""
                    }
                    .disabled(!recorder.canMarkSet)
                }
                if study.phase == .simulation {
                    Button("Tandai clear di host") {
                        recorder.markClear(hostReference: nonempty(hostReference))
                        hostReference = ""
                    }
                    .disabled(!recorder.canMarkClear)
                }
            } else {
                Text("Kontrol izin aktif")
            }
            Button("Hentikan rekaman", action: recorder.stop)
        } header: {
            Text("Perekaman")
        }
    }

    private var observationSection: some View {
        Section("Core Location teramati") {
            LabeledContent("Fix tersimpan", value: recorder.samples.formatted())
            LabeledContent("Callback pada fase ini", value: recorder.phaseCallbacks.formatted())
            if let fix = recorder.lastFix {
                LabeledContent("Waktu fix") {
                    Text(fix.timestamp, format: .dateTime.hour().minute().second())
                        .monospacedDigit()
                }
                LabeledContent("Akurasi horizontal") {
                    Text(fix.horizontalIsValid ? fix.horizontalAccuracy.formatted(.number.precision(.fractionLength(1))) + " m" : "Invalid")
                }
                LabeledContent("Sumber simulasi", value: flagLabel(fix.source?.simulated))
                LabeledContent("Sumber aksesori", value: flagLabel(fix.source?.accessory))
            } else {
                Text("Menunggu callback lokasi.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var exportSection: some View {
        Section {
            if recorder.captures.isEmpty {
                Text("Belum ada rekaman.")
                    .foregroundStyle(.secondary)
            }
            if let name = recorder.exportedName {
                VStack(alignment: .leading, spacing: 4) {
                    Label("JSONL disimpan ke File", systemImage: "checkmark.circle")
                    Text("Di iPhone Saya › Diagnostik Lokasi › JSONL › \(name)")
                        .font(.footnote)
                }
            }
            ForEach(recorder.captures) { capture in
                Button {
                    recorder.export(capture)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Ekspor JSONL lokal", systemImage: "square.and.arrow.down")
                        Text(capture.modified, format: .dateTime.day().month().year().hour().minute().second())
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(capture.name)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Berkas rekaman")
        } footer: {
            Text("Ekspor tersimpan di folder JSONL dalam penyimpanan lokal aplikasi.")
        }
    }

    private func coordinateFields(title: String, latitude: Binding<String>, longitude: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.subheadline.weight(.semibold))
            TextField("Latitude", text: latitude)
                .accessibilityLabel("\(title), latitude")
                .keyboardType(.numbersAndPunctuation)
            TextField("Longitude", text: longitude)
                .accessibilityLabel("\(title), longitude")
                .keyboardType(.numbersAndPunctuation)
        }
    }

    private func start() {
        do {
            let study: Study? = if mode == .cycles {
                try Study(
                    physical: coordinate(referenceLatitude, referenceLongitude),
                    target: coordinate(targetLatitude, targetLongitude)
                )
            } else {
                nil
            }
            let bundle = Bundle.main
            recorder.issue = nil
            hostReference = ""
            recorder.start(study: study, setup: DiagnosticRecord.SessionSetup(
                deviceAlias: alias.trimmingCharacters(in: .whitespacesAndNewlines),
                hardwareModel: LocationRecorder.hardwareModel,
                osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                appVersion: bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown",
                appBuild: bundle.infoDictionary?["CFBundleVersion"] as? String ?? "unknown",
                bridgeArtifact: study == nil ? nil : nonempty(bridgeArtifact),
                driverVersion: study == nil ? nil : nonempty(driverVersion),
                connection: study == nil ? "not_applicable" : connection,
                developerImage: study == nil ? nil : nonempty(developerImage),
                conditions: nonempty(conditions),
                physicalReference: study?.physical,
                physicalReferenceKind: study == nil ? nil : referenceKind,
                target: study?.target
            ))
        } catch {
            recorder.issue = error.localizedDescription
        }
    }

    private func coordinate(_ latitude: String, _ longitude: String) throws -> Coordinate {
        func parse(_ value: String) -> Double? {
            Double(value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
        }
        guard let latitude = parse(latitude), let longitude = parse(longitude) else {
            throw Study.ConfigurationError.invalidCoordinates
        }
        return Coordinate(latitude: latitude, longitude: longitude)
    }

    private func nonempty(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private var permissionLabel: String {
        switch recorder.authorization.status {
        case "not_determined": "Belum diminta"
        case "restricted": "Dibatasi"
        case "denied": "Ditolak"
        case "authorized_when_in_use": "Saat digunakan"
        case "authorized_always": "Selalu"
        default: "Belum diketahui"
        }
    }

    private var accuracyLabel: String {
        switch recorder.authorization.accuracy {
        case "full": "Penuh"
        case "reduced": "Dikurangi"
        default: "Tidak tersedia"
        }
    }

    private func flagLabel(_ value: Bool?) -> String {
        guard let value else { return "Tidak tersedia" }
        return value ? "Ya" : "Tidak"
    }

    private func phaseTitle(_ phase: Study.Phase) -> String {
        switch phase {
        case .baseline: "Baseline fisik"
        case .preSet: "Sebelum set"
        case .simulation: "Observasi simulasi"
        case .recovery: "Pemulihan fisik"
        case .completed: "Selesai"
        }
    }

    private func phaseDetail(_ study: Study) -> String {
        switch study.phase {
        case .baseline: "Rekam lokasi di titik referensi fisik selama 120 detik."
        case .preSet: "Tandai set tepat sebelum menerapkan target di GeoBridge."
        case .simulation: "Amati fix setelah set. Tandai clear tepat sebelum menghentikan simulasi di GeoBridge."
        case .recovery: "Siklus berikutnya dimulai setelah pemulihan fisik terukur."
        case .completed: "Rekaman siap diekspor."
        }
    }
}
