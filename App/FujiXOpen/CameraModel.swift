import Foundation
import ImageIO
import Observation
import UIKit
import FujiKit

protocol CameraConnection: Sendable {
    func connect(name: String, mode: CameraSession.InitializationMode) async throws
    func getDeviceInfo(fallbackModel: String?) async throws -> DeviceInfo
    func reportedBatteryLevel() async throws -> UInt8?
    func getStorageIDs() async throws -> [UInt32]
    func getStorageInfo(_ id: UInt32) async throws -> StorageInfo
    func getObjectHandles(storageID: UInt32) async throws -> [UInt32]
    func getObjectInfo(_ handle: UInt32) async throws -> ObjectInfo
    func getThumbnail(_ handle: UInt32) async throws -> Data
    func getObject(_ handle: UInt32, sink: @escaping @Sendable (Data) async throws -> Void) async throws
    func telemetry() async -> AsyncStream<ConnectionTelemetry>
    func close() async throws
}

protocol PartialPreviewReading: Sendable {
    var supportsPartialPreviews: Bool { get async }
    func readPreview(_ handle: UInt32, consume: @escaping @Sendable (Data) async -> Bool) async throws
}

protocol CameraPropertyControlling: Sendable {
    func enterXAppRemoteShooting() async throws -> [UInt16: DevicePropertyDescription]
    func exitXAppRemoteShooting() async throws
    func batchPropertyDescriptions(_ codes: [UInt16]) async throws -> [UInt16: DevicePropertyDescription]
    func getPropertyDescription(_ code: UInt16) async throws -> DevicePropertyDescription
    func getPropertyValue(_ code: UInt16, dataType: PTPDataType) async throws -> PTPPropertyValue
    func setPropertyValue(_ code: UInt16, value: PTPPropertyValue) async throws
    func pollEvents() async throws -> [CameraEvent]
}

extension CameraSession: CameraConnection, PartialPreviewReading, CameraPropertyControlling {}

enum PreviewPurpose {
    case display, prefetch, detail
}

@MainActor
private final class PreviewRequest {
    var wanted = true
}

private actor PreviewBuffer {
    let filename: String
    private var file: TransferFile?
    private(set) var bytes = 0
    private(set) var embedded: UIImage?
    private(set) var metadata: CameraShotMetadata?
    private(set) var writeError: Error?

    init(filename: String) { self.filename = filename }

    func append(_ data: Data) async throws {
        if bytes == 0 && metadata == nil {
            metadata = FujiEXIFParser.parse(jpegData: data)
        }
        bytes += data.count
        if file == nil { file = try TransferFile(filename: filename) }
        try await file?.write(data)
    }

    func remove() async { await file?.remove() }

    func consume(_ data: Data, purpose: PreviewPurpose) async -> Bool {
        let first = bytes == 0
        if first && metadata == nil {
            metadata = FujiEXIFParser.parse(jpegData: data)
        }
        bytes += data.count
        if first && purpose == .prefetch {
            embedded = EmbeddedJPEG.image(in: data)
            if embedded == nil, data.suffix(2) == Data([0xff, 0xd9]) {
                embedded = CameraModel.decodeImage(CGImageSourceCreateWithData(data as CFData, nil), maxPixels: 240)
            }
            return false
        }
        do {
            if file == nil { file = try TransferFile(filename: filename) }
            try await file?.write(data)
        }
        catch { writeError = error; return false }
        return true
    }

    func finish(purpose: PreviewPurpose) async throws -> UIImage? {
        if let writeError { throw writeError }
        if let embedded { return embedded }
        guard purpose != .prefetch, let file else { return nil }
        try await file.finish()
        let source = CGImageSourceCreateWithURL(file.url as CFURL, nil)
        var limit = 4096
        if purpose == .display, let source,
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int {
            limit = min(limit, max(1536, (max(width, height) + 1) / 2))
        }
        return CameraModel.decodeImage(source, maxPixels: limit)
    }
}

protocol PhotoImporting: Sendable {
    func authorize() async throws
    func importPhoto(at url: URL, originalFilename: String) async throws
}

struct CameraObject: Identifiable {
    let id: UInt32
    let info: ObjectInfo
    var format: ObjectFormat? {
        ObjectFormat(rawValue: info.format) ?? (info.filename.lowercased().hasSuffix(".raf") ? .raf : nil)
    }
    var isRAW: Bool { format == .raf }
}

struct CameraStorage: Identifiable {
    let id: UInt32
    let info: StorageInfo
}

actor TransferFile {
    let url: URL
    private var handle: FileHandle?
    init(filename: String) throws {
        let suffix = URL(fileURLWithPath: filename).pathExtension
        url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(suffix)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do { handle = try FileHandle(forWritingTo: url) }
        catch { try? FileManager.default.removeItem(at: url); throw error }
    }
    func write(_ data: Data) throws { try handle?.write(contentsOf: data) }
    func finish() throws { try handle?.close(); handle = nil }
    func remove() {
        try? handle?.close()
        handle = nil
        try? FileManager.default.removeItem(at: url)
    }
}

@MainActor @Observable
final class CameraConnectionTrace {
    private(set) var lines: [String] = []

    func record(_ message: String, at date: Date = .now) {
        lines.append("\(date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))) \(message)")
        if lines.count > 250 { lines.removeFirst(lines.count - 250) }
    }

    nonisolated func reporter(_ subsystem: String) -> @Sendable (String) -> Void {
        { [weak self] message in
            let timestamp = Date.now
            Task { @MainActor in self?.record("\(subsystem): \(message)", at: timestamp) }
        }
    }
}

@MainActor @Observable
final class CameraModel {
    enum Filter: String, CaseIterable { case all = "All", jpeg = "JPEG", raw = "RAW" }
    var host = "192.168.0.1"
    var port = "55740"
    var candidates: [DiscoveredCamera] = []
    var device: DeviceInfo?
    var battery: UInt8?
    var storages: [CameraStorage] = []
    var objects: [CameraObject] = []
    var selected: Set<UInt32> = []
    var filter: Filter = .all
    var telemetry = ConnectionTelemetry()
    var busy = false
    private(set) var authorizing = false
    private(set) var restoringConnection = false
    var searching = false
    var error: String?
    var searched = false
    var completed: Set<UInt32> = []
    var fileProgress: [UInt32: Double] = [:]
    var overallProgress: Double = 0
    var transferSummary: String?
    var disconnectNotice: String?
    private(set) var loadingThumbnail = false
    private(set) var loadingGallery = false
    private(set) var galleryRevision = 0
    private(set) var thumbnailRevision = 0
    private(set) var loadingObjectsCount: Int?
    @ObservationIgnored var onPhotoImported: (@MainActor (UInt64, Data?) -> Void)?
    @ObservationIgnored var onPhotoMetadata: (@MainActor (CameraShotMetadata) -> Void)?
    let trace = CameraConnectionTrace()
    @ObservationIgnored private var session: (any CameraConnection)?
    @ObservationIgnored private var connectedCamera: DiscoveredCamera?
    @ObservationIgnored private var resumeCamera: DiscoveredCamera?
    @ObservationIgnored private var isBackgrounded = false
    @ObservationIgnored private var telemetryTask: Task<Void, Never>?
    @ObservationIgnored private var keepaliveTask: Task<Void, Never>?
    @ObservationIgnored private var statusRefresh: Task<Void, Never>?
    @ObservationIgnored private var connectionGeneration = 0
    @ObservationIgnored private let thumbnails: NSCache<NSNumber, UIImage> = {
        let cache = NSCache<NSNumber, UIImage>()
        cache.countLimit = 128
        return cache
    }()
    @ObservationIgnored private let previews: NSCache<NSNumber, UIImage> = {
        let cache = NSCache<NSNumber, UIImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()
    @ObservationIgnored private var previewRequest: PreviewRequest?
    @ObservationIgnored private var previewWork: Task<UIImage?, Error>?
    private(set) var readingPreview = false
    @ObservationIgnored private var missingThumbnails: Set<UInt32> = []
    @ObservationIgnored private var thumbnailUnsupported = false
    @ObservationIgnored private let keepaliveSleep: @Sendable () async throws -> Void
    @ObservationIgnored private let discovery: @Sendable (String, UInt16) -> any CameraDiscovering
    @ObservationIgnored private let makeSession: @Sendable (String, UInt16) async throws -> any CameraConnection
    @ObservationIgnored private let importer: any PhotoImporting
    @ObservationIgnored private var initializationMode: CameraSession.InitializationMode = .wirelessCommunication
    private(set) var xAppRemoteModeActive = false
    var isGalleryOnlyMode: Bool { initializationMode == .bluetoothXApp && !xAppRemoteModeActive }
    @ObservationIgnored lazy var pairing = CameraPairing(bluetooth: CoreCameraBluetooth(), trace: trace,
        connectWhenReachable: { [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.connectGallery(waitForRoute: true)
        }) { [weak self] in
        guard let self else { throw PTPError.disconnected }
        try await self.connectAfterBluetoothHandoff()
    }

    init(importer: any PhotoImporting = PhotoLibraryImporter(),
         keepaliveSleep: @escaping @Sendable () async throws -> Void = {
             try await Task.sleep(for: .seconds(5))
         },
         discovery: @escaping @Sendable (String, UInt16) -> any CameraDiscovering = {
             CameraDiscovery(hosts: [$0], port: $1)
         },
         makeSession: (@Sendable (String, UInt16) async throws -> any CameraConnection)? = nil) {
        self.importer = importer
        self.keepaliveSleep = keepaliveSleep
        self.discovery = discovery
        let report = trace.reporter("PTP")
        self.makeSession = makeSession ?? { host, port in
            try await CameraSession(transport: SocketTransport.connect(host: host, port: port), trace: report)
        }
    }

    var visibleObjects: [CameraObject] {
        objects.filter { filter == .all || (filter == .raw ? $0.format == .raf : $0.format == .jpeg) }
    }

    func setBackgrounded(_ backgrounded: Bool) {
        guard backgrounded != isBackgrounded else { return }
        isBackgrounded = backgrounded
        if backgrounded {
            if let connectedCamera { resumeCamera = connectedCamera }
        } else {
            resumeIfNeeded()
        }
    }

    private func resumeIfNeeded() {
        guard !isBackgrounded, !busy, let candidate = resumeCamera else { return }
        resumeCamera = nil
        busy = true; restoringConnection = true
        Task { await restoreConnection(to: candidate) }
    }

    private func restoreConnection(to candidate: DiscoveredCamera) async {
        defer {
            restoringConnection = false
            finishOperation()
        }
        if !isBackgrounded, let session {
            do {
                try await readBattery(from: session)
                return
            } catch {
                clearConnection()
                try? await session.close()
            }
        }
        guard !isBackgrounded else {
            resumeCamera = candidate
            return
        }
        error = nil
        do { try await openConnection(to: candidate) }
        catch {
            self.error = "Couldn’t reconnect: \(String(describing: error)). Check camera Wi-Fi and reconnect."
        }
    }

    private func finishOperation() {
        busy = false
        resumeIfNeeded()
    }

    func find() async {
        guard !busy else { return }
        guard let number = UInt16(port), number > 0 else { error = "Enter a port from 1 to 65535."; return }
        busy = true; searching = true; error = nil
        defer { finishOperation() }
        candidates = await discovery(host.trimmingCharacters(in: .whitespacesAndNewlines), number).discover()
        searched = true; searching = false
    }

    func connect(_ candidate: DiscoveredCamera) async {
        guard !busy, session == nil else { return }
        busy = true; error = nil; disconnectNotice = nil
        initializationMode = .wirelessCommunication
        defer { finishOperation() }
        do { try await openConnection(to: candidate) }
        catch { self.error = String(describing: error) }
    }

    func connectAfterBluetoothHandoff() async throws {
        _ = try await connectGallery(waitForRoute: false)
    }

    func connectGallery(waitForRoute: Bool) async throws -> Bool {
        guard !busy, session == nil else { throw PTPError.busy }
        busy = true; error = nil; disconnectNotice = nil
        initializationMode = .bluetoothXApp
        defer { finishOperation() }
        return try await openConnection(to: DiscoveredCamera(host: "192.168.0.1", port: FujiWire.commandPort),
                                        waitForRoute: waitForRoute)
    }

    func openGalleryOnExistingWiFi() async {
        guard !busy, session == nil else { return }
        do {
            for attempt in 0..<5 {
                if try await connectGallery(waitForRoute: true) { return }
                guard attempt < 4 else { break }
                try await Task.sleep(for: .seconds(1))
            }
            self.error = "Couldn’t open the gallery yet. Stay on the camera’s Wi-Fi and try again."
        } catch {
            self.error = "Couldn’t open the gallery: \(String(describing: error)). Stay on the camera’s Wi-Fi and try again."
        }
    }

    func openRemoteSettingsOnExistingWiFi() async {
        guard !busy, session == nil else { return }
        busy = true; error = nil
        initializationMode = .remoteShooting
        defer { finishOperation() }
        do {
            for attempt in 0..<5 {
                if try await openConnection(
                    to: DiscoveredCamera(host: "192.168.0.1", port: FujiWire.commandPort),
                    waitForRoute: true
                ) {
                    return
                }
                guard attempt < 4 else { break }
                try await Task.sleep(for: .seconds(1))
            }
            self.error = "Couldn’t connect for remote settings yet. Stay on the camera’s Wi-Fi and try again."
        } catch {
            self.error = "Couldn’t open remote settings: \(String(describing: error))."
        }
    }

    func switchToRemoteMode() async throws -> [UInt16: DevicePropertyDescription] {
        let descriptions = try await performPropertyOperation { controller in
            try await controller.enterXAppRemoteShooting()
        }
        xAppRemoteModeActive = true
        return descriptions
    }

    func switchToGalleryModeIfNeeded() async {
        guard xAppRemoteModeActive else { return }
        do {
            try await performPropertyOperation { controller in
                try await controller.exitXAppRemoteShooting()
            }
            xAppRemoteModeActive = false
        } catch {
        }
    }

    func performPropertyOperation<T>(
        _ body: (any CameraPropertyControlling) async throws -> T
    ) async throws -> T {
        while busy || authorizing {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let controller = session as? any CameraPropertyControlling else {
            throw PTPError.response(ResponseCode.operationNotSupported.rawValue)
        }
        busy = true
        defer { finishOperation() }
        do {
            return try await body(controller)
        } catch {
            if let ptp = error as? PTPError {
                if case .response = ptp {
                } else {
                    await connectionLost(ptp)
                }
            }
            throw error
        }
    }

    @discardableResult
    private func openConnection(to candidate: DiscoveredCamera, waitForRoute: Bool = false) async throws -> Bool {
        var connection: (any CameraConnection)?
        var stage = "TCP open"
        do {
            trace.record("Opening TCP to \(candidate.host):\(candidate.port)")
            let camera = try await makeSession(candidate.host, candidate.port)
            connection = camera
            try Task.checkCancellation()
            trace.record("TCP open")
            telemetryTask = Task { [weak self] in
                for await value in await camera.telemetry() {
                    guard !Task.isCancelled else { break }
                    self?.telemetry = value
                    if value.state == .failed, let self, !self.busy {
                        self.busy = true
                        await self.connectionLost(PTPError.disconnected)
                        self.finishOperation()
                        break
                    }
                }
            }
            stage = "PTP initialization"
            try await camera.connect(name: "Fuji X Open", mode: initializationMode)
            stage = "device information"
            let fallback = initializationMode == .bluetoothXApp ? pairing.savedCamera?.name ?? "Fujifilm camera" : nil
            let info = try await camera.getDeviceInfo(fallbackModel: fallback)
            stage = "battery status"
            try await readBattery(from: camera)
            stage = "storage enumeration"
            var storageValues: [CameraStorage] = []
            do {
                for id in try await camera.getStorageIDs() {
                    storageValues.append(CameraStorage(id: id, info: try await camera.getStorageInfo(id)))
                }
            } catch PTPError.response(ResponseCode.operationNotSupported.rawValue) where initializationMode == .bluetoothXApp {
                trace.record("Standard storage query unsupported (2005). Continuing with XApp gallery.")
            }
            try Task.checkCancellation()
            storages = storageValues
            session = camera; device = info
            connectedCamera = candidate
            trace.record("Gallery connection ready")
            if isBackgrounded { resumeCamera = candidate }
            startKeepalive()
            return true
        } catch {
            if waitForRoute, let failure = error as? PTPError, Self.isTransientRouteFailure(failure) {
                if connection != nil {
                    trace.record("Waiting for camera PTP (\(failure)); cleaning up local session")
                    try? await connection?.close()
                    telemetryTask?.cancel()
                    keepaliveTask?.cancel(); keepaliveTask = nil
                    battery = nil; storages = []
                } else {
                    trace.record("Waiting for camera network (\(failure))")
                }
                return false
            }
            trace.record("\(stage) failed: \(Self.transportFailure(error))")
            if connection != nil { trace.record("Cleaning up local PTP session after setup failure") }
            try? await connection?.close()
            telemetryTask?.cancel()
            keepaliveTask?.cancel(); keepaliveTask = nil
            battery = nil; storages = []
            throw error
        }
    }

    private static func isTransientRouteFailure(_ failure: PTPError) -> Bool {
        switch failure {
        case .timeout, .socket(EHOSTUNREACH), .socket(ENETUNREACH), .socket(ENETDOWN),
             .socket(ECONNREFUSED), .socket(ETIMEDOUT), .socket(EHOSTDOWN):
            return true
        default:
            return false
        }
    }

    func loadObjects() async {
        if xAppRemoteModeActive {
            await switchToGalleryModeIfNeeded()
        }
        guard !loadingGallery, !busy, !authorizing, let initialSession = session else { return }
        let generation = connectionGeneration
        loadingGallery = true
        error = nil
        loadingObjectsCount = nil
        defer {
            loadingGallery = false
            loadingObjectsCount = nil
        }
        let handles: [UInt32]
        busy = true
        do {
            handles = try await initialSession.getObjectHandles(storageID: .max)
            finishOperation()
        } catch {
            finishOperation()
            await handleCameraError(error)
            return
        }
        guard generation == connectionGeneration, !xAppRemoteModeActive else { return }
        loadingObjectsCount = handles.count
        galleryRevision += 1
        let revision = galleryRevision
        previews.removeAllObjects()
        thumbnails.removeAllObjects()
        missingThumbnails.removeAll()
        thumbnailRevision += 1
        objects = []
        selected.formIntersection(handles)
        if handles.isEmpty {
            return
        }
        var values: [CameraObject] = []
        values.reserveCapacity(handles.count)
        var cursor = 0
        var isFirstBatch = true
        do {
            while cursor < handles.count {
                let batchSize = isFirstBatch ? 8 : 12
                isFirstBatch = false
                let end = min(cursor + batchSize, handles.count)
                var batchObjects: [CameraObject] = []
                batchObjects.reserveCapacity(end - cursor)
                for index in cursor..<end {
                    guard let activeSession = try await waitForGallerySlot(generation: generation, revision: revision) else {
                        return
                    }
                    busy = true
                    let info: ObjectInfo
                    do {
                        info = try await activeSession.getObjectInfo(handles[index])
                        finishOperation()
                    } catch {
                        finishOperation()
                        throw error
                    }
                    let object = CameraObject(id: handles[index], info: info)
                    values.append(object)
                    batchObjects.append(object)
                }
                guard generation == connectionGeneration, revision == galleryRevision else { return }
                objects = values
                cursor = end
                for object in batchObjects {
                    guard (try await waitForGallerySlot(generation: generation, revision: revision)) != nil else {
                        return
                    }
                    if cachedThumbnail(for: object) != nil || missingThumbnails.contains(object.id) || thumbnailUnsupported {
                        continue
                    }
                    _ = await thumbnail(for: object)
                }
            }
        } catch is CancellationError {
        } catch {
            await handleCameraError(error)
        }
    }

    private func waitForGallerySlot(generation: Int, revision: Int) async throws -> (any CameraConnection)? {
        while busy || authorizing || isBackgrounded || readingPreview || previewRequest != nil {
            try Task.checkCancellation()
            if generation != connectionGeneration || revision != galleryRevision || xAppRemoteModeActive || session == nil {
                return nil
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        try Task.checkCancellation()
        guard generation == connectionGeneration,
              revision == galleryRevision,
              !xAppRemoteModeActive,
              let session else { return nil }
        return session
    }

    func cachedPreview(for object: CameraObject) -> UIImage? {
        previews.object(forKey: NSNumber(value: object.id))
    }

    func cachedThumbnail(for object: CameraObject) -> UIImage? {
        thumbnails.object(forKey: NSNumber(value: object.id))
    }

    func thumbnail(for object: CameraObject) async -> UIImage? {
        if let image = cachedThumbnail(for: object) { return image }
        let revision = galleryRevision
        let partial = await (session as? any PartialPreviewReading)?.supportsPartialPreviews == true
        while busy || authorizing || isBackgrounded {
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return nil }
        }
        guard !Task.isCancelled, revision == galleryRevision, let session else { return nil }
        let key = NSNumber(value: object.id)
        if let image = thumbnails.object(forKey: key) { return image }
        guard !thumbnailUnsupported, !missingThumbnails.contains(object.id) else { return nil }
        if partial {
            guard !object.isRAW else { return nil }
            do {
                let image = try await preview(for: object, purpose: .prefetch)
                if image == nil, !Task.isCancelled, revision == galleryRevision {
                    missingThumbnails.insert(object.id)
                }
                return image
            } catch { return nil }
        }
        busy = true; loadingThumbnail = true
        return await Task { () -> UIImage? in
            defer { loadingThumbnail = false; finishOperation() }
            do {
                let data = try await session.getThumbnail(object.id)
                if let image = Self.decodeImage(CGImageSourceCreateWithData(data as CFData, nil), maxPixels: 240) {
                    thumbnails.setObject(image, forKey: key)
                    thumbnailRevision += 1
                    return image
                }
                missingThumbnails.insert(object.id)
            } catch PTPError.response(let code) {
                if code == ResponseCode.operationNotSupported.rawValue { thumbnailUnsupported = true }
                missingThumbnails.insert(object.id)
            } catch { await handleCameraError(error) }
            return nil
        }.value
    }

    func preview(for object: CameraObject, purpose: PreviewPurpose = .display) async throws -> UIImage? {
        try Task.checkCancellation()
        let start = ContinuousClock.now
        let revision = galleryRevision
        if object.isRAW {
            return purpose == .display ? await thumbnail(for: object) : nil
        }
        if purpose == .prefetch {
            let ext = (object.info.filename as NSString).pathExtension.lowercased()
            guard object.format == .jpeg, ext == "jpg" || ext == "jpeg" else { return nil }
            if let image = cachedThumbnail(for: object) { return image }
            if missingThumbnails.contains(object.id) { return nil }
        }
        let key = NSNumber(value: object.id)
        if purpose == .display, let image = cachedPreview(for: object) {
            recordPreview(object, source: "cache", bytes: 0, since: start)
            return image
        }
        if purpose != .prefetch { previewRequest?.wanted = false }
        while busy || authorizing {
            try Task.checkCancellation()
            if purpose == .prefetch && (authorizing || !readingPreview || isBackgrounded) { return nil }
            if let previewWork {
                _ = await previewWork.result
            } else {
                try await Task.sleep(for: .milliseconds(15))
            }
        }
        try Task.checkCancellation()
        if purpose == .prefetch && isBackgrounded { return nil }
        guard revision == galleryRevision, let session else { throw PTPError.disconnected }
        busy = true
        loadingThumbnail = purpose == .prefetch
        readingPreview = true
        let request = PreviewRequest()
        previewRequest = request
        let work = Task { () throws -> UIImage? in
            defer {
                previewWork = nil
                previewRequest = nil
                loadingThumbnail = false
                readingPreview = false
                finishOperation()
            }
            let reader = session as? any PartialPreviewReading
            let partial = await reader?.supportsPartialPreviews == true
            if purpose == .prefetch && !partial { return nil }
            let buffer = PreviewBuffer(filename: object.info.filename)
            do {
                if partial, let reader {
                    try await reader.readPreview(object.id) { data in
                        guard await request.wanted else { return false }
                        let more = await buffer.consume(data, purpose: purpose)
                        return await request.wanted && more
                    }
                } else {
                    try await session.getObject(object.id) { try await buffer.append($0) }
                }
                if let metadata = await buffer.metadata {
                    onPhotoMetadata?(metadata)
                }
                guard request.wanted, revision == galleryRevision else { throw CancellationError() }
                let image = try await buffer.finish(purpose: purpose)
                await buffer.remove()
                guard request.wanted, revision == galleryRevision else { throw CancellationError() }
                if purpose == .prefetch, let image {
                    thumbnails.setObject(image, forKey: key)
                    thumbnailRevision += 1
                } else if purpose == .display, let image, let cg = image.cgImage {
                    if cachedThumbnail(for: object) == nil,
                       let small = await image.byPreparingThumbnail(ofSize: CGSize(width: 240, height: 240)) {
                        guard request.wanted, revision == galleryRevision else { throw CancellationError() }
                        thumbnails.setObject(small, forKey: key)
                        thumbnailRevision += 1
                    }
                    previews.setObject(image, forKey: key, cost: cg.bytesPerRow * cg.height)
                }
                let source = await buffer.embedded == nil ? "object" : "embedded"
                let bytes = partial ? await buffer.bytes : Int(object.info.size)
                recordPreview(object, source: "\(purpose) \(source)", bytes: bytes, since: start)
                return image
            } catch {
                await buffer.remove()
                if let ptp = error as? PTPError { await handleCameraError(ptp) }
                throw error
            }
        }
        previewWork = work
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            Task { @MainActor in request.wanted = false }
        }
    }

    private func recordPreview(_ object: CameraObject, source: String, bytes: Int, since start: ContinuousClock.Instant) {
        let duration = start.duration(to: .now).components
        let ms = duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000
        trace.record("Preview \(object.info.filename) \(source): \(bytes) bytes, \(ms) ms")
    }

    nonisolated fileprivate static func decodeImage(_ source: CGImageSource?, maxPixels: Int) -> UIImage? {
        guard let source, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    func refreshStatus() async {
        guard !isBackgrounded, !busy, let session else { return }
        busy = true
        let refresh = Task {
            defer { finishOperation() }
            trace.record("PTP keepalive: reading battery")
            do { try await readBattery(from: session) }
            catch { await connectionLost(error) }
        }
        statusRefresh = refresh
        await refresh.value
        statusRefresh = nil
    }

    private func readBattery(from camera: any CameraConnection) async throws {
        do { battery = try await camera.reportedBatteryLevel() }
        catch PTPError.response { battery = nil }
    }

    private func startKeepalive() {
        keepaliveTask?.cancel()
        let sleep = keepaliveSleep
        keepaliveTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await sleep() } catch { break }
                guard !Task.isCancelled, self?.session != nil else { break }
                await self?.refreshStatus()
            }
        }
    }

    private func handleCameraError(_ error: Error) async {
        if let ptp = error as? PTPError {
            if case .response = ptp {
                self.error = String(describing: ptp)
            } else {
                await connectionLost(ptp)
            }
        } else {
            self.error = error.localizedDescription
        }
    }

    private func connectionLost(_ error: Error) async {
        trace.record("PTP connection lost: \(Self.transportFailure(error))")
        let camera = session
        clearConnection()
        if resumeCamera == nil {
            self.error = "Connection lost: \(String(describing: error)). Check camera Wi-Fi and reconnect."
        }
        try? await camera?.close()
    }

    func saveSelected() async {
        await save(objects.filter { selected.contains($0.id) })
    }

    func savePhoto(_ object: CameraObject) async {
        await save(objects.filter { $0.id == object.id && !completed.contains($0.id) })
    }

    private func save(_ pending: [CameraObject]) async {
        guard (!busy || readingPreview), !authorizing, session != nil else { return }
        guard !pending.isEmpty else { return }
        let generation = connectionGeneration
        authorizing = true
        previewRequest?.wanted = false
        error = nil
        do { try await importer.authorize() }
        catch {
            if generation == connectionGeneration { self.error = error.localizedDescription }
            authorizing = false
            return
        }
        if let previewWork { _ = await previewWork.result }
        if let statusRefresh { await statusRefresh.value }
        authorizing = false
        guard generation == connectionGeneration, !busy, let session else { return }
        busy = true; error = nil; transferSummary = nil
        defer { finishOperation() }
        fileProgress = [:]; overallProgress = 0
        let total = max(1, pending.reduce(UInt64(0)) { $0 + UInt64($1.info.size) })
        var savedBytes: UInt64 = 0
        var saved = 0
        do {
            for object in pending {
                let file = try TransferFile(filename: object.info.filename)
                do {
                    let priorBytes = savedBytes
                    let sample = HeaderSampleCollector(limit: 65_536)
                    try await session.getObject(object.id) { [weak self] chunk in
                        try await file.write(chunk)
                        await sample.append(chunk)
                        await self?.advance(object: object, count: chunk.count, priorBytes: priorBytes, total: total)
                    }
                    try await file.finish()
                    do { try await importer.importPhoto(at: file.url, originalFilename: object.info.filename) }
                    catch {
                        throw ImportFailure(message: "\(object.info.filename): \(object.isRAW ? "RAW may not be supported by Photos on this device. " : "")\(error.localizedDescription)")
                    }
                    await file.remove()
                    let headerData = await sample.snapshot()
                    onPhotoImported?(UInt64(object.info.size), headerData)
                    savedBytes += UInt64(object.info.size); saved += 1
                    completed.insert(object.id)
                    selected.remove(object.id)
                } catch { await file.remove(); throw error }
            }
            overallProgress = 1
            transferSummary = "Saved \(saved) \(saved == 1 ? "photo" : "photos") to Camera Roll"
        } catch {
            await handleCameraError(error)
            if device != nil { transferSummary = "Saved \(saved) of \(pending.count) photos" }
        }
    }

    private func advance(object: CameraObject, count: Int, priorBytes: UInt64, total: UInt64) {
        let fraction = fileProgress[object.id, default: 0] + Double(count) / Double(max(1, object.info.size))
        fileProgress[object.id] = min(1, fraction)
        overallProgress = min(1, (Double(priorBytes) + fraction * Double(object.info.size)) / Double(total))
    }

    func disconnect() async {
        if loadingGallery {
            previewRequest?.wanted = false
            while busy {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        guard !busy else { return }
        busy = true; error = nil; disconnectNotice = nil
        defer { finishOperation() }
        let camera = session
        let wasRemote = xAppRemoteModeActive
        resumeCamera = nil
        clearConnection()
        do { try await camera?.close() } catch { self.error = String(describing: error) }
        await pairing.sendReturnToShootingOverBLE()
        if wasRemote {
            disconnectNotice = "Disconnected and left camera Wi-Fi. Press DISP/BACK on your camera if its screen is still waiting."
        }
    }

    func returnCameraToShooting() async {
        guard !busy else { return }
        if session != nil {
            await disconnect()
            return
        }
        busy = true; error = nil; disconnectNotice = nil
        defer { finishOperation() }
        await pairing.sendReturnToShootingOverBLE(allowReconnect: true)
        disconnectNotice = "Sent stop signal and left camera Wi-Fi. Press DISP/BACK on your camera if its screen is still waiting."
    }

    private static func transportFailure(_ error: Error) -> String {
        if let ptp = error as? PTPError { return String(describing: ptp) }
        let failure = error as NSError
        return "\(failure.domain) (\(failure.code))"
    }

    private func clearConnection() {
        connectionGeneration += 1
        keepaliveTask?.cancel(); keepaliveTask = nil
        telemetryTask?.cancel(); telemetryTask = nil; session = nil
        connectedCamera = nil
        xAppRemoteModeActive = false
        device = nil; battery = nil; storages = []; objects = []; selected = []
        galleryRevision += 1
        previews.removeAllObjects()
        thumbnails.removeAllObjects(); missingThumbnails.removeAll(); thumbnailUnsupported = false
        completed = []; fileProgress = [:]; transferSummary = nil; overallProgress = 0
        telemetry = ConnectionTelemetry()
    }
}

struct ImportFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private actor HeaderSampleCollector {
    private let limit: Int
    private var buffer = Data()

    init(limit: Int) {
        self.limit = limit
    }

    func append(_ chunk: Data) {
        guard buffer.count < limit else { return }
        let remaining = limit - buffer.count
        buffer.append(chunk.prefix(remaining))
    }

    func snapshot() -> Data {
        buffer
    }
}
