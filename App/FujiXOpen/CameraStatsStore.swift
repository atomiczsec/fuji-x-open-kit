import Foundation
import Observation
import FujiKit

@MainActor @Observable
final class CameraStatsStore {
    private(set) var stats: CameraStatistics?

    @ObservationIgnored private let fileURL: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = base.appendingPathComponent("FujiXOpen", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("camera-stats.json")
        load()
    }

    func recordConnection(
        device: DeviceInfo,
        battery: UInt8?,
        storages: [CameraStorage],
        fallbackName: String?
    ) {
        let modelName = !device.model.isEmpty ? device.model : (fallbackName ?? stats?.cameraModel ?? "Fujifilm Camera")
        var current = stats ?? CameraStatistics(cameraModel: modelName)
        if !device.model.isEmpty { current.cameraModel = device.model }
        if !device.serialNumber.isEmpty { current.serialNumber = device.serialNumber }
        if !device.version.isEmpty { current.firmwareVersion = device.version }
        current.lastConnectedAt = Date()
        if let battery { current.lastBatteryLevel = battery }
        if let primary = storages.first {
            current.lastStorageFreeBytes = primary.info.freeSpace
            current.lastStorageCapacityBytes = primary.info.capacity
        }
        current.sessionCount += 1
        stats = current
        persist()
    }

    func recordBattery(_ battery: UInt8?) {
        guard let battery, var current = stats else { return }
        current.lastBatteryLevel = battery
        current.lastConnectedAt = Date()
        stats = current
        persist()
    }

    func recordGallery(objects: [CameraObject], fallbackName: String?) {
        var current = stats ?? CameraStatistics(cameraModel: fallbackName ?? "Fujifilm Camera")
        current.lastCardPhotoCount = objects.count
        current.lastCardRAWCount = objects.filter(\.isRAW).count
        current.lastCardJPEGCount = objects.filter { $0.format == .jpeg }.count
        current.lastConnectedAt = Date()
        stats = current
        persist()
    }

    func recordImportedPhoto(byteCount: UInt64, sampleData: Data?, fallbackName: String?) {
        var current = stats ?? CameraStatistics(cameraModel: fallbackName ?? "Fujifilm Camera")
        let metadata = sampleData.flatMap { FujiEXIFParser.parse(jpegData: $0) }
        current.recordImport(byteCount: byteCount, metadata: metadata)
        current.lastConnectedAt = Date()
        stats = current
        persist()
    }

    func recordShotMetadata(_ metadata: CameraShotMetadata, fallbackName: String?) {
        var current = stats ?? CameraStatistics(cameraModel: fallbackName ?? "Fujifilm Camera")
        let previousShutter = current.shutterCount
        let previousLens = current.lensName
        current.recordShot(metadata)
        guard current.shutterCount != previousShutter || current.lensName != previousLens else { return }
        stats = current
        persist()
    }

    func recordFilmSimulation(_ name: String) {
        guard var current = stats, !name.isEmpty else { return }
        current.filmSimulationCounts[name, default: 0] += 1
        stats = current
        persist()
    }

    func recordBLEInfo(_ info: BLECameraInfo) {
        let name = info.name ?? stats?.cameraModel ?? "Fujifilm Camera"
        var current = stats ?? CameraStatistics(cameraModel: name)
        if let n = info.name, !n.isEmpty { current.cameraModel = n }
        if let s = info.serial, !s.isEmpty { current.serialNumber = s }
        if let f = info.firmware, !f.isEmpty { current.firmwareVersion = f }
        if let l = info.lensName, !l.isEmpty { current.lensName = l }
        stats = current
        persist()
    }

    func clear() {
        stats = nil
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? decoder.decode(CameraStatistics.self, from: data) {
            stats = decoded
        }
    }

    private func persist() {
        guard let stats else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(stats) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
