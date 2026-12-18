import Foundation
import FujiKit

public struct FujiCameraSimulator: Sendable {
    public actor Gallery {
        public private(set) var objects: [UInt32: Data]
        public init(objects: [UInt32: Data] = FujiCameraSimulator.objects) { self.objects = objects }
        public func setObject(_ data: Data?, for handle: UInt32) { objects[handle] = data }
    }

    public actor PropertyStore {
        public private(set) var descriptions: [UInt16: DevicePropertyDescription]
        public private(set) var lockedProperties: Set<UInt16>
        private var queuedEvents: [CameraEvent] = []

        public init(
            descriptions: [UInt16: DevicePropertyDescription] = PropertyStore.defaultDescriptions(),
            lockedProperties: Set<UInt16> = []
        ) {
            self.descriptions = descriptions
            self.lockedProperties = lockedProperties
        }

        public func supportedCodes() -> [UInt16] {
            descriptions.keys.sorted()
        }

        public func description(for code: UInt16) -> DevicePropertyDescription? {
            guard let desc = descriptions[code] else { return nil }
            if lockedProperties.contains(code) {
                return DevicePropertyDescription(
                    code: desc.code,
                    dataType: desc.dataType,
                    isWritable: false,
                    factoryDefault: desc.factoryDefault,
                    currentValue: desc.currentValue,
                    form: desc.form
                )
            }
            return desc
        }

        public func setLocked(_ locked: Bool, for code: UInt16) {
            if locked {
                lockedProperties.insert(code)
            } else {
                lockedProperties.remove(code)
            }
        }

        public func setValue(_ data: Data, for code: UInt16) -> UInt16 {
            guard let desc = descriptions[code] else {
                return ResponseCode.devicePropNotSupported.rawValue
            }
            guard desc.isWritable && !lockedProperties.contains(code) else {
                return ResponseCode.accessDenied.rawValue
            }
            guard let value = try? PTPPropertyValue.decode(data: data, dataType: desc.dataType) else {
                return ResponseCode.invalidDevicePropFormat.rawValue
            }
            guard desc.accepts(value) else {
                return ResponseCode.invalidDevicePropValue.rawValue
            }
            descriptions[code] = desc.updatingValue(value)
            if let numeric = value.uint32Value {
                queuedEvents.append(CameraEvent(propertyCode: code, value: numeric))
            }
            return ResponseCode.ok.rawValue
        }

        public func resetValue(for code: UInt16) -> UInt16 {
            guard let desc = descriptions[code] else {
                return ResponseCode.devicePropNotSupported.rawValue
            }
            guard desc.isWritable && !lockedProperties.contains(code) else {
                return ResponseCode.accessDenied.rawValue
            }
            descriptions[code] = desc.updatingValue(desc.factoryDefault)
            if let numeric = desc.factoryDefault.uint32Value {
                queuedEvents.append(CameraEvent(propertyCode: code, value: numeric))
            }
            return ResponseCode.ok.rawValue
        }

        public func drainEvents() -> [CameraEvent] {
            let events = queuedEvents
            queuedEvents.removeAll()
            return events
        }

        public static func defaultDescriptions() -> [UInt16: DevicePropertyDescription] {
            let isoValues: [PTPPropertyValue] = [
                125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600,
                2000, 2500, 3200, 4000, 5000, 6400, 12800, 0xFFFF
            ].map { .uint16(UInt16($0)) }
            let autoISOBaseValues: [PTPPropertyValue] = [
                125, 160, 200, 400, 800
            ].map { .uint16(UInt16($0)) }
            let autoISOMaxValues: [PTPPropertyValue] = [
                400, 800, 1600, 3200, 6400, 12800
            ].map { .uint16(UInt16($0)) }
            let minShutterValues: [PTPPropertyValue] = [
                0, 2500, 1250, 667, 333, 167, 80, 40, 20, 10
            ].map { .uint32(UInt32($0)) }
            let shutterValues: [PTPPropertyValue] = [
                40000, 20000, 10000, 5000, 2500, 1250, 667, 333, 167, 80, 40, 20, 10, 5, 2
            ].map { .uint32(UInt32($0)) }
            let apertureValues: [PTPPropertyValue] = [
                140, 200, 280, 400, 560, 800, 1100, 1600
            ].map { .uint16(UInt16($0)) }
            let wbValues: [PTPPropertyValue] = [
                WhiteBalancePreset.auto, .daylight, .shade, .fluorescent1, .tungsten, .kelvin, .custom1
            ].map { .uint16($0.rawValue) }
            let filmValues: [PTPPropertyValue] = FilmSimulationPreset.allCases.map { .uint16($0.rawValue) }

            let items: [DevicePropertyDescription] = [
                DevicePropertyDescription(
                    code: PTPPropertyCode.exposureIndex.rawValue,
                    dataType: .uint16,
                    isWritable: true,
                    factoryDefault: .uint16(200),
                    currentValue: .uint16(400),
                    form: .enumeration(isoValues)
                ),
                DevicePropertyDescription(
                    code: PTPPropertyCode.exposureTime.rawValue,
                    dataType: .uint32,
                    isWritable: true,
                    factoryDefault: .uint32(80),
                    currentValue: .uint32(80),
                    form: .enumeration(shutterValues)
                ),
                DevicePropertyDescription(
                    code: PTPPropertyCode.fNumber.rawValue,
                    dataType: .uint16,
                    isWritable: true,
                    factoryDefault: .uint16(280),
                    currentValue: .uint16(280),
                    form: .enumeration(apertureValues)
                ),
                DevicePropertyDescription(
                    code: PTPPropertyCode.exposureBiasCompensation.rawValue,
                    dataType: .int16,
                    isWritable: true,
                    factoryDefault: .int16(0),
                    currentValue: .int16(0),
                    form: .range(minimum: .int16(-2997), maximum: .int16(2997), step: .int16(333))
                ),
                DevicePropertyDescription(
                    code: PTPPropertyCode.whiteBalance.rawValue,
                    dataType: .uint16,
                    isWritable: true,
                    factoryDefault: .uint16(WhiteBalancePreset.auto.rawValue),
                    currentValue: .uint16(WhiteBalancePreset.auto.rawValue),
                    form: .enumeration(wbValues)
                ),
                DevicePropertyDescription(
                    code: PTPPropertyCode.exposureProgramMode.rawValue,
                    dataType: .uint16,
                    isWritable: false,
                    factoryDefault: .uint16(3),
                    currentValue: .uint16(3),
                    form: .enumeration([.uint16(1), .uint16(2), .uint16(3), .uint16(4)])
                ),
                DevicePropertyDescription(
                    code: PTPPropertyCode.exposureMeteringMode.rawValue,
                    dataType: .uint16,
                    isWritable: true,
                    factoryDefault: .uint16(3),
                    currentValue: .uint16(3),
                    form: .enumeration([.uint16(1), .uint16(2), .uint16(3), .uint16(4)])
                ),
                DevicePropertyDescription(
                    code: PTPPropertyCode.focusMode.rawValue,
                    dataType: .uint16,
                    isWritable: true,
                    factoryDefault: .uint16(2),
                    currentValue: .uint16(2),
                    form: .enumeration([.uint16(1), .uint16(2), .uint16(3)])
                ),
                DevicePropertyDescription(
                    code: FujiPropertyCode.filmSimulation.rawValue,
                    dataType: .uint16,
                    isWritable: true,
                    factoryDefault: .uint16(FilmSimulationPreset.provia.rawValue),
                    currentValue: .uint16(FilmSimulationPreset.classicChrome.rawValue),
                    form: .enumeration(filmValues)
                ),
                DevicePropertyDescription(
                    code: FujiPropertyCode.autoISOSlot.rawValue,
                    dataType: .uint16,
                    isWritable: true,
                    factoryDefault: .uint16(1),
                    currentValue: .uint16(1),
                    form: .enumeration([.uint16(0), .uint16(1), .uint16(2), .uint16(3)])
                ),
                DevicePropertyDescription(
                    code: FujiPropertyCode.autoISO1Base.rawValue,
                    dataType: .uint16,
                    isWritable: true,
                    factoryDefault: .uint16(125),
                    currentValue: .uint16(125),
                    form: .enumeration(autoISOBaseValues)
                ),
                DevicePropertyDescription(
                    code: FujiPropertyCode.autoISO1Max.rawValue,
                    dataType: .uint16,
                    isWritable: true,
                    factoryDefault: .uint16(1600),
                    currentValue: .uint16(1600),
                    form: .enumeration(autoISOMaxValues)
                ),
                DevicePropertyDescription(
                    code: FujiPropertyCode.autoISO1MinShutter.rawValue,
                    dataType: .uint32,
                    isWritable: true,
                    factoryDefault: .uint32(80),
                    currentValue: .uint32(80),
                    form: .enumeration(minShutterValues)
                ),
                DevicePropertyDescription(
                    code: FujiPropertyCode.autoISO2Base.rawValue,
                    dataType: .uint16,
                    isWritable: true,
                    factoryDefault: .uint16(200),
                    currentValue: .uint16(200),
                    form: .enumeration(autoISOBaseValues)
                ),
                DevicePropertyDescription(
                    code: FujiPropertyCode.autoISO2Max.rawValue,
                    dataType: .uint16,
                    isWritable: true,
                    factoryDefault: .uint16(3200),
                    currentValue: .uint16(3200),
                    form: .enumeration(autoISOMaxValues)
                ),
                DevicePropertyDescription(
                    code: FujiPropertyCode.autoISO2MinShutter.rawValue,
                    dataType: .uint32,
                    isWritable: true,
                    factoryDefault: .uint32(167),
                    currentValue: .uint32(167),
                    form: .enumeration(minShutterValues)
                ),
                DevicePropertyDescription(
                    code: FujiPropertyCode.autoISO3Base.rawValue,
                    dataType: .uint16,
                    isWritable: true,
                    factoryDefault: .uint16(200),
                    currentValue: .uint16(200),
                    form: .enumeration(autoISOBaseValues)
                ),
                DevicePropertyDescription(
                    code: FujiPropertyCode.autoISO3Max.rawValue,
                    dataType: .uint16,
                    isWritable: true,
                    factoryDefault: .uint16(6400),
                    currentValue: .uint16(6400),
                    form: .enumeration(autoISOMaxValues)
                ),
                DevicePropertyDescription(
                    code: FujiPropertyCode.autoISO3MinShutter.rawValue,
                    dataType: .uint32,
                    isWritable: true,
                    factoryDefault: .uint32(20),
                    currentValue: .uint32(20),
                    form: .enumeration(minShutterValues)
                )
            ]

            return Dictionary(uniqueKeysWithValues: items.map { ($0.code, $0) })
        }
    }

    public struct Configuration: Sendable {
        public var objects = FujiCameraSimulator.objects
        public var gallery: Gallery?
        public var properties: PropertyStore?
        public var lockedProperties: Set<UInt16> = []
        public var modelName = "X-SIM"
        public var firmwareVersion = "1.0"
        public var serialNumber = "SIM0001"
        public var filenames: [UInt32: String] = [:]
        public var thumbnails: [UInt32: Data] = [:]
        public var initializationFailure: UInt32?
        public var rejectedOperation: UInt16?
        public var responseCode: UInt16 = ResponseCode.generalError.rawValue
        public var batteryPayload = Data([87])
        public var deviceInfoPayload: Data?
        public var xApp = false
        public var remoteVersion: UInt32 = 0x2000C
        public var cardInserted = true
        public init() {
        }

        public init(objectsDirectory: URL) throws {
            self.init()
            objects = [:]
            let files = try FileManager.default.contentsOfDirectory(
                at: objectsDirectory, includingPropertiesForKeys: [.isRegularFileKey]
            ).sorted { $0.lastPathComponent < $1.lastPathComponent }
            for file in files {
                let ext = file.pathExtension.lowercased()
                guard ["jpg", "jpeg", "raf"].contains(ext),
                    try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                else { continue }
                let data = try Data(contentsOf: file, options: .mappedIfSafe)
                guard data.count <= Int(UInt32.max) else {
                    throw PTPError.malformed("Object exceeds PTP size limit")
                }
                let id = UInt32(objects.count + 1)
                objects[id] = data
                filenames[id] = file.lastPathComponent
            }
        }
    }

    public static let objects: [UInt32: Data] = [
        1: Data([0xff, 0xd8, 0xff, 0xd9]),
        2: Data("FUJIFILMCCD-RAW ".utf8) + Data(repeating: 0x52, count: 180_000),
    ]
    public let configuration: Configuration
    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    public func serve(transport: any PTPIPTransport) async throws {
        let wire = WireConnection(transport)
        do {
            try await serve(wire)
        } catch PTPError.disconnected {
        } catch {
            await wire.close()
            throw error
        }
        await wire.close()
    }

    private func serve(_ wire: WireConnection) async throws {
        let request = try await wire.packet()
        guard request.type == .initCommandRequest,
            request.payload.count == FujiWire.initializationPayloadSize,
            try request.payload.integer(at: 0, as: UInt32.self) == FujiWire.protocolVersion
        else {
            throw PTPError.malformed("Invalid Fuji initialization")
        }
        if let failure = configuration.initializationFailure {
            var data = Data()
            data.appendLE(failure)
            try await wire.send(Packet(.initFail, payload: data).encoded())
            return
        }
        try await wire.send(
            Packet(
                .initCommandAck, payload: FujiWire.initialization(name: "Fuji Simulator").payload
            ).encoded())
        let propertyStore = configuration.properties ?? PropertyStore(lockedProperties: configuration.lockedProperties)
        var opened = false
        let initialObjects = await configuration.gallery?.objects ?? configuration.objects
        var initialization = configuration.xApp ? xAppInitialization(objects: initialObjects) : []
        let modernXApp = configuration.xApp && configuration.remoteVersion >= 0x20007
        var downloadPrepared = false
        var downloadHandle: UInt32?
        var downloadOffset = 0
        while true {
            let command = try await wire.container()
            let objects = await configuration.gallery?.objects ?? configuration.objects
            guard command.kind == .command else {
                throw PTPError.malformed("Expected command container")
            }
            var response = ResponseCode.ok.rawValue
            var payload: Data?
            let parameter = (try? command.payload.integer(at: 0, as: UInt32.self)) ?? 0
            var outgoing: Data?
            if command.code == OperationCode.setDevicePropValue.rawValue {
                let data = try await wire.container()
                guard data.kind == .data, data.code == command.code,
                    data.transaction == command.transaction
                else {
                    throw PTPError.malformed("Invalid property data")
                }
                outgoing = data.payload
            }
            if modernXApp, initialization.isEmpty,
                command.code == OperationCode.getPreviewObjectInfo.rawValue {
                initialization = xAppGalleryListing(objects: objects)
            }
            if command.code == configuration.rejectedOperation {
                response = configuration.responseCode
            } else if !opened && command.code != OperationCode.openSession.rawValue {
                response = ResponseCode.sessionNotOpen.rawValue
            } else if opened, !initialization.isEmpty, command.code != OperationCode.closeSession.rawValue {
                let step = initialization.removeFirst()
                guard command.code == step.code.rawValue, command.payload == step.parameters,
                    outgoing == step.outgoing else {
                    throw PTPError.malformed("Unexpected XApp initialization step: \(command.code), property \(parameter)")
                }
                payload = step.reply
                response = step.response
            } else {
                switch OperationCode(rawValue: command.code) {
                case .openSession:
                    response =
                        opened ? ResponseCode.sessionAlreadyOpen.rawValue : ResponseCode.ok.rawValue
                    opened = true
                case .closeSession:
                    opened = false
                case .getDeviceInfo:
                    let supportedProps = await propertyStore.supportedCodes()
                    payload = configuration.deviceInfoPayload ?? Self.deviceInfo(
                        model: configuration.modelName,
                        version: configuration.firmwareVersion,
                        serial: configuration.serialNumber,
                        supportedProperties: [PTPPropertyCode.batteryLevel.rawValue] + supportedProps
                    )
                case .getStorageIDs:
                    payload = Self.array([0x10001])
                case .getStorageInfo:
                    payload = Self.storageInfo()
                case .getObjectHandles:
                    if modernXApp { response = ResponseCode.operationNotSupported.rawValue }
                    else { payload = Self.array(objects.keys.sorted()) }
                case .getObjectInfo:
                    if let object = objects[parameter] {
                        payload = Self.objectInfo(
                            parameter, size: object.count, filename: configuration.filenames[parameter])
                        if downloadPrepared {
                            downloadHandle = parameter
                            downloadOffset = 0
                        }
                    } else {
                        response = ResponseCode.invalidObjectHandle.rawValue
                    }
                case .getObject:
                    if modernXApp { response = ResponseCode.operationNotSupported.rawValue }
                    else { payload = objects[parameter] }
                    if payload == nil && !modernXApp {
                        response = ResponseCode.invalidObjectHandle.rawValue
                    }
                case .getThumb:
                    if let thumbnail = configuration.thumbnails[parameter] {
                        payload = thumbnail
                    } else {
                        response = ResponseCode.noThumbnailPresent.rawValue
                    }
                case .getPartialObject:
                    let count = Int(try command.payload.integer(at: 8, as: UInt32.self))
                    guard modernXApp, downloadPrepared, downloadHandle == parameter,
                        let object = objects[parameter],
                        try command.payload.integer(at: 4, as: UInt32.self) == UInt32(downloadOffset),
                        count > 0, count <= min(object.count - downloadOffset, 0x100000)
                    else { throw PTPError.malformed("Invalid XApp download sequence") }
                    payload = Data(object.dropFirst(downloadOffset).prefix(count))
                    downloadOffset += count
                case .getDevicePropDesc:
                    let code = UInt16(truncatingIfNeeded: parameter)
                    if let desc = await propertyStore.description(for: code) {
                        payload = desc.encoded()
                    } else {
                        response = ResponseCode.devicePropNotSupported.rawValue
                    }
                case .getDevicePropValue:
                    let code = UInt16(truncatingIfNeeded: parameter)
                    switch parameter {
                    case UInt32(PTPPropertyCode.batteryLevel.rawValue):
                        payload = configuration.batteryPayload
                    case UInt32(FujiPropertyCode.eventsList.rawValue):
                        let pending = await propertyStore.drainEvents()
                        var data = Data()
                        data.appendLE(UInt16(1 + pending.count))
                        data.appendLE(FujiPropertyCode.cameraState.rawValue)
                        data.appendLE(FujiCameraState.fullAccess.rawValue)
                        for event in pending {
                            data.appendLE(event.propertyCode)
                            data.appendLE(event.value)
                        }
                        payload = data
                    case UInt32(FujiPropertyCode.imageGetVersion.rawValue),
                        UInt32(FujiPropertyCode.getObjectVersion.rawValue),
                        UInt32(FujiPropertyCode.remoteGetObjectVersion.rawValue),
                        UInt32(FujiPropertyCode.remoteExVersion.rawValue):
                        var data = Data()
                        data.appendLE(UInt32(1))
                        payload = data
                    default:
                        if let desc = await propertyStore.description(for: code) {
                            payload = desc.currentValue.encoded()
                        } else {
                            response = ResponseCode.devicePropNotSupported.rawValue
                        }
                    }
                case .setDevicePropValue:
                    let code = UInt16(truncatingIfNeeded: parameter)
                    if modernXApp {
                        if parameter == UInt32(FujiPropertyCode.compressSmall.rawValue) {
                            guard outgoing == Self.integer16(2) else {
                                throw PTPError.malformed("Unexpected XApp property write")
                            }
                            if downloadHandle != nil {
                                downloadHandle = nil
                                downloadPrepared = false
                            } else {
                                downloadPrepared = true
                            }
                        } else if parameter == UInt32(FujiPropertyCode.cameraState.rawValue)
                            || parameter == UInt32(FujiPropertyCode.clientState.rawValue)
                            || parameter == UInt32(FujiPropertyCode.remoteExVersion.rawValue) {
                            break
                        } else if let outgoing, await propertyStore.description(for: code) != nil {
                            response = await propertyStore.setValue(outgoing, for: code)
                        } else {
                            throw PTPError.malformed("Unexpected XApp property write")
                        }
                    } else if let outgoing, await propertyStore.description(for: code) != nil {
                        response = await propertyStore.setValue(outgoing, for: code)
                    }
                case .resetDevicePropValue:
                    let code = UInt16(truncatingIfNeeded: parameter)
                    response = await propertyStore.resetValue(for: code)
                case .initiateOpenCapture, .terminateOpenCapture:
                    break
                case .getPropertyDescriptors:
                    let all = await propertyStore.descriptions.values.sorted { $0.code < $1.code }
                    payload = DevicePropertyDescription.encodeFujiBulkDescriptors(all)
                case .getFilterProps, .getImageImportDates, .getPreviewObjectInfo, .getPreviewThumb:
                    response = ResponseCode.operationNotSupported.rawValue
                case nil:
                    response = ResponseCode.operationNotSupported.rawValue
                }
            }
            if let payload {
                let container = FujiContainer(
                    .data, code: command.code, transaction: command.transaction, payload: payload
                ).encoded()
                for offset in stride(from: 0, to: container.count, by: 8192) {
                    try await wire.send(Data(container.dropFirst(offset).prefix(8192)))
                }
            }
            try await wire.send(
                FujiContainer(.response, code: response, transaction: command.transaction).encoded()
            )
            if command.code == OperationCode.closeSession.rawValue {
                return
            }
        }
    }

    private struct InitializationStep {
        let code: OperationCode
        let parameters: Data
        let outgoing: Data?
        let reply: Data?
        let response: UInt16

        init(_ code: OperationCode, _ parameters: [UInt32] = [], outgoing: Data? = nil,
            reply: Data? = nil, response: UInt16 = ResponseCode.ok.rawValue) {
            self.code = code
            self.parameters = parameters.reduce(into: Data()) { $0.appendLE($1) }
            self.outgoing = outgoing
            self.reply = reply
            self.response = response
        }
    }

    private func xAppInitialization(objects: [UInt32: Data]) -> [InitializationStep] {
        func read(_ code: FujiPropertyCode, _ value: UInt32) -> InitializationStep {
            InitializationStep(.getDevicePropValue, [UInt32(code.rawValue)], reply: Self.integer32(value))
        }
        func write(_ code: FujiPropertyCode, _ data: Data) -> InitializationStep {
            InitializationStep(.setDevicePropValue, [UInt32(code.rawValue)], outgoing: data)
        }
        var events = Data()
        events.appendLE(UInt16(1))
        events.appendLE(FujiPropertyCode.cameraState.rawValue)
        events.appendLE(FujiCameraState.fullAccess.rawValue)
        let event = InitializationStep(.getDevicePropValue, [UInt32(FujiPropertyCode.eventsList.rawValue)], reply: events)
        let modern = configuration.remoteVersion >= 0x20007
        var steps: [InitializationStep] = [event,
            read(.getObjectVersion, 1), read(.remoteGetObjectVersion, 1), read(.imageGetVersion, 1),
            read(.remoteVersion, configuration.remoteVersion),
            write(.clientState, Self.integer16(modern ? 20 : 5)), event, read(.storageID, 1)]
        guard modern else {
            steps.append(write(.remoteVersion, Self.integer32(FujiWire.cameraConnectRemoteVersion)))
            return steps
        }
        return steps + xAppGalleryInitialization(objects: objects)
    }

    private func xAppGalleryInitialization(objects: [UInt32: Data]) -> [InitializationStep] {
        func read(_ code: FujiPropertyCode, _ value: UInt32) -> InitializationStep {
            InitializationStep(.getDevicePropValue, [UInt32(code.rawValue)], reply: Self.integer32(value))
        }
        func write(_ code: FujiPropertyCode, _ data: Data) -> InitializationStep {
            InitializationStep(.setDevicePropValue, [UInt32(code.rawValue)], outgoing: data)
        }
        return [read(.remotePhotoViewExVersion, 3), write(.remotePhotoViewExVersion, Self.integer32(3)),
            write(.compressSmall, Self.integer16(0)), write(.enableCorrectFileSize, Self.integer16(0)),
            read(.storageID, 1)] + xAppGalleryListing(objects: objects)
    }

    private func xAppGalleryListing(objects: [UInt32: Data]) -> [InitializationStep] {
        func read(_ code: FujiPropertyCode, _ value: UInt32) -> InitializationStep {
            InitializationStep(.getDevicePropValue, [UInt32(code.rawValue)], reply: Self.integer32(value))
        }
        var steps = [InitializationStep(.getPreviewObjectInfo, [0x10000001], reply: configuration.cardInserted ? Data() : nil,
                response: configuration.cardInserted ? ResponseCode.ok.rawValue : 0x2013)]
        guard configuration.cardInserted else { return steps }
        steps += [InitializationStep(.getPreviewThumb, [0x10000001], reply: Data()),
            InitializationStep(.getFilterProps, reply: Data()), read(.filterState, 0),
            InitializationStep(.getImageImportDates, [0, 30000], reply: Data()),
            read(.filteredObjectCount, UInt32(objects.count)),
            InitializationStep(.getDevicePropValue, [UInt32(FujiPropertyCode.filteredObjectHandles.rawValue)],
                reply: Self.array(objects.keys.sorted()))]
        return steps
    }

    private static func integer16(_ value: UInt16) -> Data {
        var data = Data()
        data.appendLE(value)
        return data
    }

    private static func integer32(_ value: UInt32) -> Data {
        var data = Data()
        data.appendLE(value)
        return data
    }

    private static func array(_ values: [UInt32]) -> Data {
        var data = Data()
        data.appendLE(UInt32(values.count))
        for value in values {
            data.appendLE(value)
        }
        return data
    }

    private static func array16(_ values: [UInt16]) -> Data {
        var data = Data()
        data.appendLE(UInt32(values.count))
        for value in values {
            data.appendLE(value)
        }
        return data
    }

    private static func deviceInfo(
        model: String,
        version: String,
        serial: String,
        supportedProperties: [UInt16]
    ) -> Data {
        var data = Data()
        data.appendLE(UInt16(100))
        data.appendLE(UInt32(14))
        data.appendLE(UInt16(100))
        data.appendPTPString("FujiKit simulator")
        data.appendLE(UInt16(0))
        let ops: [UInt16] = [
            OperationCode.getDeviceInfo.rawValue,
            OperationCode.openSession.rawValue,
            OperationCode.closeSession.rawValue,
            OperationCode.getStorageIDs.rawValue,
            OperationCode.getStorageInfo.rawValue,
            OperationCode.getObjectHandles.rawValue,
            OperationCode.getObjectInfo.rawValue,
            OperationCode.getObject.rawValue,
            OperationCode.getThumb.rawValue,
            OperationCode.getDevicePropDesc.rawValue,
            OperationCode.getDevicePropValue.rawValue,
            OperationCode.setDevicePropValue.rawValue,
            OperationCode.resetDevicePropValue.rawValue,
            OperationCode.getPartialObject.rawValue
        ]
        data.append(array16(ops))
        data.append(array16([]))
        data.append(array16(supportedProperties))
        data.append(array16([]))
        data.append(array16([]))
        for value in ["FUJIFILM", model, version, serial] {
            data.appendPTPString(value)
        }
        return data
    }

    private static func storageInfo() -> Data {
        var data = Data()
        for value: UInt16 in [3, 2, 0] {
            data.appendLE(value)
        }
        data.appendLE(UInt64(8_000_000_000))
        data.appendLE(UInt64(7_000_000_000))
        data.appendLE(UInt32(1000))
        data.appendPTPString("Simulated SD")
        data.appendPTPString("FUJI")
        return data
    }

    private static func objectInfo(_ handle: UInt32, size: Int, filename: String? = nil) -> Data {
        let name = filename ?? (handle == 1 ? "DSCF0001.JPG" : "DSCF0002.RAF")
        let raw = name.lowercased().hasSuffix(".raf")
        var data = Data()
        data.appendLE(UInt32(0x10001))
        data.appendLE((raw ? ObjectFormat.raf : .jpeg).rawValue)
        data.appendLE(UInt16(0))
        data.appendLE(UInt32(size))
        data.append(Data(repeating: 0, count: 52 - data.count))
        data.appendPTPString(name)
        for _ in 0..<3 {
            data.appendPTPString("")
        }
        return data
    }
}
