import XCTest
@testable import FujiKit
import FujiCameraSimulator

final class RemoteSettingsTests: XCTestCase {
    func testPropertyDescriptionRangeAndEnumRoundTrip() throws {
        let rangeDesc = DevicePropertyDescription(
            code: PTPPropertyCode.exposureBiasCompensation.rawValue,
            dataType: .int16,
            isWritable: true,
            factoryDefault: .int16(0),
            currentValue: .int16(-666),
            form: .range(minimum: .int16(-2997), maximum: .int16(2997), step: .int16(333))
        )
        let decodedRange = try DevicePropertyDescription(data: rangeDesc.encoded())
        XCTAssertEqual(decodedRange, rangeDesc)
        XCTAssertTrue(decodedRange.accepts(.int16(333)))
        XCTAssertFalse(decodedRange.accepts(.int16(500)))
        XCTAssertEqual(decodedRange.allowedValues.count, 19)

        let enumDesc = DevicePropertyDescription(
            code: PTPPropertyCode.exposureIndex.rawValue,
            dataType: .uint16,
            isWritable: true,
            factoryDefault: .uint16(200),
            currentValue: .uint16(800),
            form: .enumeration([.uint16(125), .uint16(200), .uint16(400), .uint16(800)])
        )
        let decodedEnum = try DevicePropertyDescription(data: enumDesc.encoded())
        XCTAssertEqual(decodedEnum, enumDesc)
        XCTAssertEqual(
            ExposureValueFormatter.format(code: PTPPropertyCode.exposureIndex.rawValue, value: .uint16(800)),
            "ISO 800"
        )
        XCTAssertEqual(
            ExposureValueFormatter.format(code: PTPPropertyCode.fNumber.rawValue, value: .uint16(280)),
            "f/2.8"
        )
        XCTAssertEqual(
            ExposureValueFormatter.format(code: PTPPropertyCode.exposureTime.rawValue, value: .uint32(80)),
            "1/125s"
        )
        XCTAssertEqual(
            ExposureValueFormatter.format(code: PTPPropertyCode.exposureBiasCompensation.rawValue, value: .int16(1000)),
            "+1.0 EV"
        )
    }

    func testRemoteShootingSessionPropertyReadWriteAndEvents() async throws {
        var config = FujiCameraSimulator.Configuration()
        config.modelName = "X-T30 III"
        config.firmwareVersion = "1.10"
        config.lockedProperties = [PTPPropertyCode.exposureTime.rawValue]
        let (client, server) = InMemoryTransport.pair()
        let simulator = FujiCameraSimulator(configuration: config)
        let serverTask = Task { try await simulator.serve(transport: server) }
        defer { serverTask.cancel() }

        let session = CameraSession(transport: client)
        try await session.connect(mode: .remoteShooting)

        let info = try await session.getDeviceInfo()
        XCTAssertEqual(info.model, "X-T30 III")
        XCTAssertTrue(info.supports(operation: .getDevicePropDesc))
        XCTAssertTrue(info.supports(property: PTPPropertyCode.exposureIndex.rawValue))

        let descriptions = try await session.batchPropertyDescriptions(CameraCapabilityProfile.corePropertyCodes)
        XCTAssertEqual(descriptions[PTPPropertyCode.exposureIndex.rawValue]?.currentValue, .uint16(400))
        XCTAssertEqual(descriptions[PTPPropertyCode.exposureTime.rawValue]?.isWritable, false)

        try await session.setPropertyValue(PTPPropertyCode.exposureIndex.rawValue, value: .uint16(1600))
        let updatedISO = try await session.getPropertyValue(PTPPropertyCode.exposureIndex.rawValue, dataType: .uint16)
        XCTAssertEqual(updatedISO, .uint16(1600))

        let events = try await session.pollEvents()
        XCTAssertTrue(events.contains(CameraEvent(propertyCode: PTPPropertyCode.exposureIndex.rawValue, value: 1600)))

        do {
            try await session.setPropertyValue(PTPPropertyCode.exposureTime.rawValue, value: .uint32(40))
            XCTFail("Expected accessDenied for dial-locked shutter speed")
        } catch PTPError.response(let code) {
            XCTAssertEqual(code, ResponseCode.accessDenied.rawValue)
        }

        let capability = CameraCapabilityProfile(device: info, descriptions: descriptions)
        XCTAssertEqual(capability.modelSpec.modelFamily, "X-T30 III")
        XCTAssertNotNil(capability.dialGuidance(for: PTPPropertyCode.exposureTime.rawValue))
        XCTAssertNil(capability.dialGuidance(for: PTPPropertyCode.exposureIndex.rawValue))

        try await session.close()
        try await serverTask.value
    }

    func testAutoISOExtractionAndDiffWrites() {
        let descriptions = FujiCameraSimulator.PropertyStore.defaultDescriptions()
        let state = AutoISOState.extract(from: descriptions)
        XCTAssertEqual(state.activeSlot, .auto1)
        XCTAssertEqual(state.profiles.count, 3)
        XCTAssertTrue(state.isSlotWritable)
        XCTAssertTrue(state.areProfilesWritable)

        var updated = state.profile(for: .auto2)!
        updated.maxSensitivity = 6400
        updated.minShutterSpeed = 40
        let writes = state.pendingWrites(for: updated, descriptions: descriptions)
        XCTAssertEqual(writes.count, 2)
        XCTAssertTrue(writes.contains { $0.0 == FujiPropertyCode.autoISO2Max.rawValue && $0.1 == .uint16(6400) })
        XCTAssertTrue(writes.contains { $0.0 == FujiPropertyCode.autoISO2MinShutter.rawValue && $0.1 == .uint32(40) })
    }

    func testExposurePresetDiffPlanSkipsUnchangedAndDialLocked() {
        var descriptions = FujiCameraSimulator.PropertyStore.defaultDescriptions()
        let lockedShutter = DevicePropertyDescription(
            code: PTPPropertyCode.exposureTime.rawValue,
            dataType: .uint32,
            isWritable: false,
            factoryDefault: .uint32(80),
            currentValue: .uint32(80),
            form: .enumeration([.uint32(80), .uint32(40), .uint32(10)])
        )
        descriptions[PTPPropertyCode.exposureTime.rawValue] = lockedShutter
        let device = DeviceInfo(model: "X-T30 III", version: "1.10")
        let capability = CameraCapabilityProfile(device: device, descriptions: descriptions)

        let preset = ExposurePreset(
            name: "Action Test",
            environment: .action,
            iso: 400,
            shutterSpeed: 10,
            aperture: 560,
            whiteBalance: .daylight
        )
        let plan = preset.applyPlan(against: descriptions, capability: capability)
        XCTAssertTrue(plan.unchanged.contains(PTPPropertyCode.exposureIndex.rawValue))
        XCTAssertEqual(plan.writes.count, 2)
        XCTAssertEqual(plan.skipped.count, 1)
        XCTAssertEqual(plan.skipped.first?.code, PTPPropertyCode.exposureTime.rawValue)
        XCTAssertTrue(plan.skipped.first?.reason.lowercased().contains("shutter speed dial") == true)

        let captured = ExposurePreset.capture(name: "Current", from: descriptions)
        XCTAssertEqual(captured.iso, 400)
        XCTAssertEqual(captured.filmSimulation, .classicChrome)
    }

    func testCameraBackupSnapshotDiffAndRestorePlan() {
        var originalDescriptions = FujiCameraSimulator.PropertyStore.defaultDescriptions()
        let device = DeviceInfo(model: "X-T30 III", version: "1.10", serialNumber: "XT3001")
        let backup = CameraBackup.snapshot(name: "Studio", device: device, descriptions: originalDescriptions)

        XCTAssertTrue(backup.isModelCompatible(with: "X-T30 III"))
        XCTAssertFalse(backup.isModelCompatible(with: "X-T5"))

        originalDescriptions[PTPPropertyCode.exposureIndex.rawValue] =
            originalDescriptions[PTPPropertyCode.exposureIndex.rawValue]!.updatingValue(.uint16(3200))
        originalDescriptions[FujiPropertyCode.filmSimulation.rawValue] =
            originalDescriptions[FujiPropertyCode.filmSimulation.rawValue]!.updatingValue(.uint16(FilmSimulationPreset.velvia.rawValue))

        let plan = backup.restorePlan(against: originalDescriptions)
        XCTAssertEqual(plan.writes.count, 2)
        XCTAssertTrue(plan.writes.contains { $0.code == PTPPropertyCode.exposureIndex.rawValue && $0.value == .uint16(400) })
        XCTAssertTrue(plan.writes.contains {
            $0.code == FujiPropertyCode.filmSimulation.rawValue
                && $0.value == .uint16(FilmSimulationPreset.classicChrome.rawValue)
        })
    }

    func testNativeBLEBackupReadAndUpload() async throws {
        let payload = Data((0..<450).map { UInt8($0 % 251) })
        let peripheral = MockBackupGATTPeripheral(downloadPayload: payload, chunkSize: 128)
        let driver = FujiBLEDriver(peripheral: peripheral)

        let supported = try await driver.supportsNativeBackup()
        XCTAssertTrue(supported)

        let downloaded = try await driver.readBackupData()
        XCTAssertEqual(downloaded, payload)

        try await driver.uploadBackupData(payload)
        let uploaded = await peripheral.uploadedPayload()
        XCTAssertEqual(uploaded, payload)
    }

    func testXAppGallerySkipsGetPropDescWithoutClosingSession() async throws {
        var config = FujiCameraSimulator.Configuration()
        config.xApp = true
        let (client, server) = InMemoryTransport.pair()
        let simulator = Task { try await FujiCameraSimulator(configuration: config).serve(transport: server) }
        let session = CameraSession(transport: client)
        try await session.connect(mode: .bluetoothXApp)
        let descriptions = try await session.batchPropertyDescriptions(CameraCapabilityProfile.corePropertyCodes)
        XCTAssertTrue(descriptions.isEmpty)
        let battery = try await session.batteryLevel()
        XCTAssertEqual(battery, 87)
        try await session.close()
        try await simulator.value
    }

    func testFujiEXIFParserExtractsShutterCountLensAndISO() {
        let jpeg = Self.makeSyntheticFujiJPEG(shutterCount: 4219, lens: "XF23mmF2 R WR", iso: 800)
        let parsed = FujiEXIFParser.parse(jpegData: jpeg)
        XCTAssertEqual(parsed?.shutterCount, 4219)
        XCTAssertEqual(parsed?.lensModel, "XF23mmF2 R WR")
        XCTAssertEqual(parsed?.iso, 800)

        var stats = CameraStatistics(cameraModel: "X-T5")
        stats.recordImport(byteCount: 12_500_000, metadata: parsed)
        XCTAssertEqual(stats.shutterCount, 4219)
        XCTAssertEqual(stats.lensName, "XF23mmF2 R WR")
        XCTAssertEqual(stats.totalPhotosImported, 1)
        XCTAssertEqual(stats.totalBytesImported, 12_500_000)
    }

    func testXAppInPlaceRemoteShootingSwitchAndBulkDescriptors() async throws {
        var config = FujiCameraSimulator.Configuration()
        config.xApp = true
        let (client, server) = InMemoryTransport.pair()
        let simulator = Task { try await FujiCameraSimulator(configuration: config).serve(transport: server) }
        let session = CameraSession(transport: client)
        try await session.connect(mode: .bluetoothXApp)

        let descriptions = try await session.enterXAppRemoteShooting()
        XCTAssertFalse(descriptions.isEmpty)
        XCTAssertEqual(descriptions[PTPPropertyCode.exposureIndex.rawValue]?.currentValue, .uint16(400))
        let active = await session.isXAppRemoteActive
        XCTAssertTrue(active)

        try await session.setPropertyValue(PTPPropertyCode.exposureIndex.rawValue, value: .uint16(1600))
        let updatedISO = try await session.getPropertyValue(PTPPropertyCode.exposureIndex.rawValue, dataType: .uint16)
        XCTAssertEqual(updatedISO, .uint16(1600))

        try await session.exitXAppRemoteShooting()
        let activeAfterExit = await session.isXAppRemoteActive
        XCTAssertFalse(activeAfterExit)

        try await session.close()
        try await simulator.value
    }

    private static func makeSyntheticFujiJPEG(shutterCount: UInt32, lens: String, iso: UInt16) -> Data {
        var maker = Data("FUJIFILM".utf8)
        maker.appendLE(UInt32(12))
        maker.appendLE(UInt16(1))
        maker.appendLE(UInt16(0x1438))
        maker.appendLE(UInt16(4))
        maker.appendLE(UInt32(1))
        maker.appendLE(shutterCount)

        let lensBytes = Data(lens.utf8) + Data([0])

        var tiff = Data([0x49, 0x49, 0x2A, 0x00])
        tiff.appendLE(UInt32(8))
        tiff.appendLE(UInt16(1))
        tiff.appendLE(UInt16(0x8769))
        tiff.appendLE(UInt16(4))
        tiff.appendLE(UInt32(1))
        let exifIFDOffset: UInt32 = 8 + 2 + 12 + 4
        tiff.appendLE(exifIFDOffset)
        tiff.appendLE(UInt32(0))

        let exifEntriesCount: UInt16 = 3
        let afterExifIFD = Int(exifIFDOffset) + 2 + Int(exifEntriesCount) * 12 + 4
        let lensOffset = UInt32(afterExifIFD)
        let makerOffset = UInt32(afterExifIFD + lensBytes.count)

        tiff.appendLE(exifEntriesCount)
        tiff.appendLE(UInt16(0x8827))
        tiff.appendLE(UInt16(3))
        tiff.appendLE(UInt32(1))
        tiff.appendLE(iso)
        tiff.appendLE(UInt16(0))

        tiff.appendLE(UInt16(0xA434))
        tiff.appendLE(UInt16(2))
        tiff.appendLE(UInt32(lensBytes.count))
        tiff.appendLE(lensOffset)

        tiff.appendLE(UInt16(0x927C))
        tiff.appendLE(UInt16(7))
        tiff.appendLE(UInt32(maker.count))
        tiff.appendLE(makerOffset)

        tiff.appendLE(UInt32(0))
        tiff.append(lensBytes)
        tiff.append(maker)

        var app1Payload = Data([0x45, 0x78, 0x69, 0x66, 0x00, 0x00])
        app1Payload.append(tiff)
        let app1Length = UInt16(app1Payload.count + 2)

        var jpeg = Data([0xFF, 0xD8, 0xFF, 0xE1])
        jpeg.append(UInt8(app1Length >> 8))
        jpeg.append(UInt8(app1Length & 0xFF))
        jpeg.append(app1Payload)
        jpeg.append(contentsOf: [0xFF, 0xD9])
        return jpeg
    }
}

private actor MockBackupGATTPeripheral: GATTPeripheral {
    private let downloadPayload: Data
    private let chunkSize: UInt16
    private var uploaded = Data()
    private var continuation: AsyncStream<GATTNotification>.Continuation?

    init(downloadPayload: Data, chunkSize: UInt16) {
        self.downloadPayload = downloadPayload
        self.chunkSize = chunkSize
    }

    func uploadedPayload() -> Data { uploaded }

    func discover() async throws -> [String: Set<String>] {
        [
            FujiBLE.Control.service: [
                FujiBLE.Control.readBackup.uuid,
                FujiBLE.Control.uploadBackup.uuid
            ],
            FujiBLE.Files.service: [
                FujiBLE.Files.info.uuid,
                FujiBLE.Files.chunkSize.uuid,
                FujiBLE.Files.chunk.uuid
            ]
        ]
    }

    func read(_ characteristic: GATTCharacteristic) async throws -> [UInt8] {
        if characteristic == FujiBLE.Files.info {
            var data = Data()
            data.appendLE(UInt32(downloadPayload.count))
            return Array(data)
        }
        if characteristic == FujiBLE.Files.chunkSize {
            var data = Data()
            data.appendLE(chunkSize)
            return Array(data)
        }
        return []
    }

    func write(_ value: [UInt8], to characteristic: GATTCharacteristic, withResponse: Bool) async throws {
        if characteristic == FujiBLE.Control.readBackup {
            let chunk = Int(chunkSize)
            for offset in stride(from: 0, to: downloadPayload.count, by: chunk) {
                let slice = Array(downloadPayload[offset..<min(downloadPayload.count, offset + chunk)])
                continuation?.yield(GATTNotification(characteristic: FujiBLE.Files.chunk, value: slice))
            }
        } else if characteristic == FujiBLE.Control.uploadBackup {
            uploaded = Data()
        } else if characteristic == FujiBLE.Files.chunk {
            uploaded.append(contentsOf: value)
        }
    }

    func setNotify(_ enabled: Bool, for characteristic: GATTCharacteristic) async throws {
    }

    func notifications() async -> AsyncStream<GATTNotification> {
        AsyncStream { continuation in
            self.continuation = continuation
        }
    }
}
