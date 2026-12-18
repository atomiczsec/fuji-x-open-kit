import Foundation
import Observation
import FujiKit

@MainActor @Observable
final class CameraSettingsStore {
    private(set) var descriptions: [UInt16: DevicePropertyDescription] = [:]
    private(set) var capability: CameraCapabilityProfile?
    private(set) var autoISO = AutoISOState()
    private(set) var presets: [ExposurePreset] = []
    private(set) var backups: [CameraBackup] = []
    private(set) var loading = false
    private(set) var applying = false
    private(set) var lastResult: PresetApplyResult?
    var statusMessage: String?
    var error: String?

    @ObservationIgnored private let presetsURL: URL
    @ObservationIgnored private let backupsURL: URL
    @ObservationIgnored private var pendingWriteTasks: [UInt16: Task<Void, Never>] = [:]

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = base.appendingPathComponent("FujiXOpen", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        presetsURL = folder.appendingPathComponent("exposure-presets.json")
        backupsURL = folder.appendingPathComponent("camera-backups.json")
        loadPersistedPresets()
        loadPersistedBackups()
    }

    func resetSessionState() {
        for task in pendingWriteTasks.values { task.cancel() }
        pendingWriteTasks.removeAll()
        descriptions = [:]
        capability = nil
        autoISO = AutoISOState()
        lastResult = nil
        statusMessage = nil
        error = nil
    }

    func switchToRemoteMode(on model: CameraModel) async {
        guard let device = model.device else { return }
        loading = true
        error = nil
        statusMessage = nil
        defer { loading = false }
        do {
            let loaded = try await model.switchToRemoteMode()
            descriptions = loaded
            rebuildDerivedState(device: device)
            if loaded.isEmpty {
                error = "Switched to Remote Shooting mode, but the camera reported no controllable properties."
            } else {
                statusMessage = "Remote Shooting active (\(loaded.count) properties)."
            }
        } catch {
            self.error = "Couldn’t switch to Remote Shooting: \(String(describing: error))"
        }
    }

    func loadSettings(from model: CameraModel, force: Bool = false) async {
        guard let device = model.device else { return }
        if model.isGalleryOnlyMode {
            descriptions = [:]
            rebuildDerivedState(device: device)
            return
        }
        if !force && !descriptions.isEmpty { return }
        loading = true
        error = nil
        defer { loading = false }
        let requestedCodes = Array(Set(
            CameraCapabilityProfile.corePropertyCodes + device.devicePropertiesSupported
        )).sorted()
        do {
            let loaded: [UInt16: DevicePropertyDescription]
            if model.xAppRemoteModeActive {
                loaded = try await model.switchToRemoteMode()
            } else {
                loaded = try await model.performPropertyOperation { controller in
                    try await controller.batchPropertyDescriptions(requestedCodes)
                }
            }
            descriptions = loaded
            rebuildDerivedState(device: device)
        } catch {
            self.error = "Couldn’t load camera settings: \(String(describing: error))"
        }
    }

    func syncChangedProperties(from model: CameraModel) async {
        guard let device = model.device, !descriptions.isEmpty, !applying else { return }
        do {
            let events = try await model.performPropertyOperation { controller in
                try await controller.pollEvents()
            }
            let changedCodes = Set(events.map(\.propertyCode)).intersection(descriptions.keys)
            guard !changedCodes.isEmpty else { return }
            let refreshed = try await model.performPropertyOperation { controller in
                try await controller.batchPropertyDescriptions(Array(changedCodes).sorted())
            }
            for (code, desc) in refreshed {
                descriptions[code] = desc
            }
            rebuildDerivedState(device: device)
        } catch {
        }
    }

    func setProperty(_ code: UInt16, value: PTPPropertyValue, on model: CameraModel) {
        guard let previous = descriptions[code], previous.currentValue != value else { return }
        guard previous.isWritable else {
            error = capability?.dialGuidance(for: code) ?? "\(ExposureValueFormatter.propertyName(for: code)) is read-only."
            return
        }
        descriptions[code] = previous.updatingValue(value)
        if let device = model.device {
            rebuildDerivedState(device: device)
        }
        error = nil
        statusMessage = nil
        pendingWriteTasks[code]?.cancel()
        pendingWriteTasks[code] = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(90))
                try Task.checkCancellation()
                try await model.performPropertyOperation { controller in
                    try await controller.setPropertyValue(code, value: value)
                }
                self?.pendingWriteTasks.removeValue(forKey: code)
            } catch is CancellationError {
                return
            } catch {
                guard let self else { return }
                self.pendingWriteTasks.removeValue(forKey: code)
                self.descriptions[code] = previous
                if let device = model.device {
                    self.rebuildDerivedState(device: device)
                }
                if let guidance = self.capability?.dialGuidance(for: code) {
                    self.error = guidance
                } else {
                    self.error = "Couldn’t update \(ExposureValueFormatter.propertyName(for: code)): \(String(describing: error))"
                }
            }
        }
    }

    func selectAutoISOSlot(_ slot: AutoISOSlot, on model: CameraModel) async {
        guard let desc = descriptions[FujiPropertyCode.autoISOSlot.rawValue],
              let value = PTPPropertyValue.integer(Int(slot.rawValue), as: desc.dataType)
        else {
            error = "Auto ISO selection is not supported by this camera."
            return
        }
        setProperty(FujiPropertyCode.autoISOSlot.rawValue, value: value, on: model)
    }

    func saveAutoISOProfile(_ profile: AutoISOProfile, on model: CameraModel) async {
        guard let device = model.device else { return }
        let writes = autoISO.pendingWrites(for: profile, descriptions: descriptions)
        guard !writes.isEmpty else {
            statusMessage = "\(profile.slot.displayName) already matches camera."
            return
        }
        applying = true
        error = nil
        statusMessage = nil
        defer { applying = false }
        var applied = 0
        for (code, value) in writes {
            do {
                try await model.performPropertyOperation { controller in
                    try await controller.setPropertyValue(code, value: value)
                }
                if let existing = descriptions[code] {
                    descriptions[code] = existing.updatingValue(value)
                }
                applied += 1
            } catch {
                self.error = "Failed updating \(ExposureValueFormatter.propertyName(for: code)): \(String(describing: error))"
            }
        }
        rebuildDerivedState(device: device)
        if applied > 0 {
            statusMessage = "Updated \(profile.slot.displayName) (\(applied) \(applied == 1 ? "setting" : "settings"))."
        }
    }

    func applyPreset(_ preset: ExposurePreset, on model: CameraModel) async {
        if descriptions.isEmpty {
            await loadSettings(from: model)
        }
        guard let device = model.device else { return }
        let plan = preset.applyPlan(against: descriptions, capability: capability)
        await executePlan(plan, label: preset.name, on: model, device: device)
    }

    func saveCurrentAsPreset(name: String, environment: ExposureEnvironment, notes: String = "") {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let preset = ExposurePreset.capture(
            name: trimmed,
            environment: environment,
            notes: notes,
            from: descriptions
        )
        presets.insert(preset, at: 0)
        persistPresets()
        statusMessage = "Saved preset “\(trimmed)”."
    }

    func upsertPreset(_ preset: ExposurePreset) {
        if let index = presets.firstIndex(where: { $0.id == preset.id }) {
            presets[index] = preset
        } else {
            presets.insert(preset, at: 0)
        }
        persistPresets()
    }

    func deletePreset(id: UUID) {
        presets.removeAll { $0.id == id }
        persistPresets()
    }

    func resetDefaultPresets() {
        let custom = presets.filter { !$0.isBuiltIn }
        presets = ExposurePreset.defaults + custom
        persistPresets()
    }

    func createSnapshotBackup(name: String, notes: String = "", from model: CameraModel) async {
        if descriptions.isEmpty {
            await loadSettings(from: model)
        }
        guard let device = model.device else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? "\(device.model) Backup" : trimmed
        let backup = CameraBackup.snapshot(
            name: title,
            notes: notes,
            device: device,
            descriptions: descriptions
        )
        backups.insert(backup, at: 0)
        persistBackups()
        statusMessage = "Saved backup “\(title)” (\(backup.properties.count) settings)."
    }

    func restoreBackup(_ backup: CameraBackup, on model: CameraModel) async {
        if descriptions.isEmpty {
            await loadSettings(from: model)
        }
        guard let device = model.device else { return }
        guard backup.metadata.kind == .logicalSnapshot else {
            error = "Full BLE backups require an active Bluetooth link to restore."
            return
        }
        let plan = backup.restorePlan(against: descriptions, capability: capability)
        await executePlan(plan, label: backup.metadata.name, on: model, device: device)
    }

    func renameBackup(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = backups.firstIndex(where: { $0.id == id }) else { return }
        backups[index].metadata.name = trimmed
        persistBackups()
    }

    func deleteBackup(id: UUID) {
        backups.removeAll { $0.id == id }
        persistBackups()
    }

    func exportBackupJSON(_ backup: CameraBackup) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(backup) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func executePlan(
        _ plan: PresetApplyPlan,
        label: String,
        on model: CameraModel,
        device: DeviceInfo
    ) async {
        applying = true
        error = nil
        statusMessage = nil
        defer { applying = false }
        var applied: [UInt16] = []
        var failed: [PresetSkipReason] = []
        for write in plan.writes {
            do {
                try await model.performPropertyOperation { controller in
                    try await controller.setPropertyValue(write.code, value: write.value)
                }
                if let existing = descriptions[write.code] {
                    descriptions[write.code] = existing.updatingValue(write.value)
                }
                applied.append(write.code)
            } catch {
                let reason = capability?.dialGuidance(for: write.code) ?? String(describing: error)
                failed.append(
                    PresetSkipReason(
                        code: write.code,
                        name: ExposureValueFormatter.propertyName(for: write.code),
                        reason: reason
                    )
                )
            }
        }
        rebuildDerivedState(device: device)
        let result = PresetApplyResult(
            applied: applied,
            unchanged: plan.unchanged,
            skipped: plan.skipped,
            failed: failed
        )
        lastResult = result
        statusMessage = "\(label): \(result.summary)"
    }

    private func rebuildDerivedState(device: DeviceInfo) {
        capability = CameraCapabilityProfile(device: device, descriptions: descriptions)
        autoISO = AutoISOState.extract(from: descriptions)
    }

    private func loadPersistedPresets() {
        if let data = try? Data(contentsOf: presetsURL),
           let decoded = try? JSONDecoder().decode([ExposurePreset].self, from: data),
           !decoded.isEmpty {
            presets = decoded
        } else {
            presets = ExposurePreset.defaults
        }
    }

    private func persistPresets() {
        if let data = try? JSONEncoder().encode(presets) {
            try? data.write(to: presetsURL, options: .atomic)
        }
    }

    private func loadPersistedBackups() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: backupsURL),
           let decoded = try? decoder.decode([CameraBackup].self, from: data) {
            backups = decoded
        } else {
            backups = []
        }
    }

    private func persistBackups() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(backups) {
            try? data.write(to: backupsURL, options: .atomic)
        }
    }
}
