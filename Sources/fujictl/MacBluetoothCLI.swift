import Foundation
import FujiKit

#if canImport(CoreBluetooth)
@preconcurrency import CoreBluetooth

struct DiscoveredBLECamera: Sendable {
    let id: UUID
    let name: String
    let rssi: Int
    let kind: FujiBLEKind
}

enum CLIBleError: Error, LocalizedError {
    case unavailable(String)
    case timedOut
    case disconnected
    case busy

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason): return reason
        case .timedOut: return "Bluetooth operation timed out. Wake the camera on the shooting display and try again."
        case .disconnected: return "Camera disconnected over Bluetooth."
        case .busy: return "Another Bluetooth operation is in progress."
        }
    }
}

final class MacBLECentral: NSObject, @unchecked Sendable, CBCentralManagerDelegate {
    private let queue = DispatchQueue(label: "org.fujikit.cli.ble")
    private var central: CBCentralManager?
    private var stateContinuation: CheckedContinuation<CBManagerState, Never>?
    private var discovered: [UUID: (DiscoveredBLECamera, CBPeripheral)] = [:]
    private var connectContinuation: CheckedContinuation<MacBLEPeripheral, Error>?
    private var activePeripheral: MacBLEPeripheral?

    func start() async throws {
        let state = await withCheckedContinuation { (continuation: CheckedContinuation<CBManagerState, Never>) in
            queue.async {
                if let existing = self.central, existing.state != .unknown {
                    continuation.resume(returning: existing.state)
                    return
                }
                self.stateContinuation = continuation
                self.central = CBCentralManager(delegate: self, queue: self.queue)
            }
        }
        guard state == .poweredOn else {
            throw CLIBleError.unavailable("Bluetooth is not powered on (state=\(state.rawValue)).")
        }
    }

    func scan(duration: Duration) async throws -> [DiscoveredBLECamera] {
        try await start()
        queue.sync {
            discovered.removeAll()
            central?.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        }
        try await Task.sleep(for: duration)
        return queue.sync {
            central?.stopScan()
            return discovered.values.map(\.0).sorted { $0.rssi > $1.rssi }
        }
    }

    func scanFirst(timeout: Duration) async throws -> (DiscoveredBLECamera, CBPeripheral) {
        try await start()
        queue.sync {
            discovered.removeAll()
            central?.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        }
        defer {
            queue.sync { central?.stopScan() }
        }
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if let found = queue.sync(execute: { discovered.values.first }) {
                return found
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw CLIBleError.timedOut
    }

    func connect(_ peripheral: CBPeripheral) async throws -> MacBLEPeripheral {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<MacBLEPeripheral, Error>) in
            queue.async {
                guard let central = self.central, central.state == .poweredOn else {
                    continuation.resume(throwing: CLIBleError.unavailable("Bluetooth unavailable"))
                    return
                }
                let adapter = MacBLEPeripheral(peripheral: peripheral, queue: self.queue)
                self.activePeripheral = adapter
                self.connectContinuation = continuation
                central.connect(peripheral, options: nil)
            }
        }
    }

    func disconnect() {
        queue.sync {
            central?.stopScan()
            if let adapter = activePeripheral {
                adapter.handleDisconnect(CLIBleError.disconnected)
                central?.cancelPeripheralConnection(adapter.peripheral)
            }
            activePeripheral = nil
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if let cont = stateContinuation, central.state != .unknown {
            stateContinuation = nil
            cont.resume(returning: central.state)
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        guard let manufacturer = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data else { return }
        var services = ((advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? [])
            + (advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? []))
            .map { $0.uuidString.uppercased() }
        if services.contains(FujiBLE.Pairing.secureService) {
            services.append(FujiBLE.Advertising.secure)
        }
        guard let kind = FujiBLE.advertisement(manufacturerData: Array(manufacturer), services: services) else { return }
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? "Fujifilm Camera"
        let camera = DiscoveredBLECamera(id: peripheral.identifier, name: name, rssi: RSSI.intValue, kind: kind)
        discovered[peripheral.identifier] = (camera, peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard let adapter = activePeripheral, adapter.peripheral === peripheral else { return }
        let cont = connectContinuation
        connectContinuation = nil
        cont?.resume(returning: adapter)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let cont = connectContinuation
        connectContinuation = nil
        cont?.resume(throwing: error ?? CLIBleError.disconnected)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if let adapter = activePeripheral, adapter.peripheral === peripheral {
            adapter.handleDisconnect(error ?? CLIBleError.disconnected)
        }
        if let cont = connectContinuation {
            connectContinuation = nil
            cont.resume(throwing: error ?? CLIBleError.disconnected)
        }
    }
}

final class MacBLEPeripheral: NSObject, @unchecked Sendable, GATTPeripheral, CBPeripheralDelegate {
    let peripheral: CBPeripheral
    private let queue: DispatchQueue
    private var characteristics: [GATTCharacteristic: CBCharacteristic] = [:]
    private var inventory: [String: Set<String>]?
    private var requestedService: String?
    private var discoveringServices: Set<String> = []
    private var discoveredInventory: [String: Set<String>] = [:]
    private var pending: CheckedContinuation<[UInt8], Error>?
    private var operationKey = ""
    private var streams: [UUID: AsyncStream<GATTNotification>.Continuation] = [:]

    init(peripheral: CBPeripheral, queue: DispatchQueue) {
        self.peripheral = peripheral
        self.queue = queue
        super.init()
        peripheral.delegate = self
    }

    private func canonical(_ uuid: CBUUID) -> String {
        let value = uuid.uuidString.uppercased()
        if value.count == 4 { return "0000\(value)-0000-1000-8000-00805F9B34FB" }
        if value.count == 8 { return "\(value)-0000-1000-8000-00805F9B34FB" }
        return value
    }

    private func key(for characteristic: CBCharacteristic) -> GATTCharacteristic? {
        guard let service = characteristic.service else { return nil }
        return GATTCharacteristic(service: canonical(service.uuid), uuid: canonical(characteristic.uuid))
    }

    private func finish(_ result: Result<[UInt8], Error>) {
        let cont = pending
        pending = nil
        operationKey = ""
        cont?.resume(with: result)
    }

    private func perform(_ key: String, action: @escaping () throws -> Void) async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[UInt8], Error>) in
            queue.async {
                guard self.pending == nil else {
                    continuation.resume(throwing: CLIBleError.busy)
                    return
                }
                self.pending = continuation
                self.operationKey = key
                do {
                    try action()
                } catch {
                    self.finish(.failure(error))
                }
            }
        }
    }

    func discover() async throws -> [String: Set<String>] {
        if let existing = queue.sync(execute: { inventory }) { return existing }
        return try await discoverServices(nil)
    }

    func discover(service: String) async throws -> [String: Set<String>] {
        let upper = service.uppercased()
        if let existing = queue.sync(execute: { inventory }) {
            return existing.filter { $0.key == upper }
        }
        return try await discoverServices(upper)
    }

    private func discoverServices(_ service: String?) async throws -> [String: Set<String>] {
        _ = try await perform("discover") {
            self.requestedService = service
            self.discoveringServices = []
            self.discoveredInventory = [:]
            self.peripheral.discoverServices(service.map { [CBUUID(string: $0)] })
        }
        return queue.sync { discoveredInventory }
    }

    func read(_ characteristic: GATTCharacteristic) async throws -> [UInt8] {
        try await perform("read:\(characteristic.uuid)") {
            guard let found = self.characteristics[characteristic] else {
                throw FujiBLEError.missingCharacteristic(characteristic)
            }
            self.peripheral.readValue(for: found)
        }
    }

    func write(_ value: [UInt8], to characteristic: GATTCharacteristic, withResponse: Bool) async throws {
        if withResponse {
            _ = try await perform("write:\(characteristic.uuid)") {
                guard let found = self.characteristics[characteristic] else {
                    throw FujiBLEError.missingCharacteristic(characteristic)
                }
                self.peripheral.writeValue(Data(value), for: found, type: .withResponse)
            }
        } else {
            try queue.sync {
                guard let found = characteristics[characteristic] else {
                    throw FujiBLEError.missingCharacteristic(characteristic)
                }
                peripheral.writeValue(Data(value), for: found, type: .withoutResponse)
            }
        }
    }

    func setNotify(_ enabled: Bool, for characteristic: GATTCharacteristic) async throws {
        _ = try await perform("notify:\(characteristic.uuid)") {
            guard let found = self.characteristics[characteristic] else {
                throw FujiBLEError.missingCharacteristic(characteristic)
            }
            self.peripheral.setNotifyValue(enabled, for: found)
        }
    }

    func notifications() async -> AsyncStream<GATTNotification> {
        let id = UUID()
        return AsyncStream(bufferingPolicy: .bufferingNewest(32)) { continuation in
            queue.async { [weak self] in
                guard let self else { return }
                self.streams[id] = continuation
                continuation.onTermination = { [weak self] _ in
                    self?.queue.async { self?.streams.removeValue(forKey: id) }
                }
            }
        }
    }

    func handleDisconnect(_ error: Error) {
        finish(.failure(error))
        for stream in streams.values { stream.finish() }
        streams.removeAll()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard operationKey == "discover" else { return }
        if let error { finish(.failure(error)); return }
        let services = (peripheral.services ?? []).filter { requestedService == nil || canonical($0.uuid) == requestedService }
        discoveredInventory = Dictionary(services.map { (canonical($0.uuid), []) }, uniquingKeysWith: { first, _ in first })
        discoveringServices = Set(discoveredInventory.keys)
        if services.isEmpty {
            if requestedService == nil { inventory = discoveredInventory }
            finish(.success([]))
            return
        }
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard operationKey == "discover" else { return }
        let serviceID = canonical(service.uuid)
        guard discoveringServices.remove(serviceID) != nil else { return }
        if let error { finish(.failure(error)); return }
        for characteristic in service.characteristics ?? [] {
            if let key = key(for: characteristic) {
                characteristics[key] = characteristic
                discoveredInventory[serviceID, default: []].insert(key.uuid)
            }
        }
        if discoveringServices.isEmpty {
            if requestedService == nil { inventory = discoveredInventory }
            finish(.success([]))
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let key = key(for: characteristic) else { return }
        let value = Array(characteristic.value ?? Data())
        if operationKey == "read:\(key.uuid)" {
            if let error { finish(.failure(error)) } else { finish(.success(value)) }
        }
        if error == nil {
            for stream in streams.values {
                stream.yield(GATTNotification(characteristic: key, value: value))
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let key = key(for: characteristic), operationKey == "write:\(key.uuid)" else { return }
        if let error { finish(.failure(error)) } else { finish(.success([])) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard let key = key(for: characteristic), operationKey == "notify:\(key.uuid)" else { return }
        if let error { finish(.failure(error)) } else { finish(.success([])) }
    }
}

enum MacBluetoothCLI {
    static func run(arguments: [String]) async throws {
        func option(_ name: String) -> String? {
            guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else {
                return nil
            }
            return arguments[index + 1]
        }
        guard let subcommand = arguments.first, ["scan", "info", "handoff"].contains(subcommand) else {
            print("fujictl ble scan|info|handoff [--gallery|--remote] [--name ClientName] [--timeout N] [--hold N] [--trace]")
            return
        }
        let timeoutSeconds = Double(option("--timeout") ?? "15") ?? 15
        let clientName = option("--name") ?? "FujiKit"
        let verbose = arguments.contains("--trace")
        let central = MacBLECentral()
        defer { central.disconnect() }

        switch subcommand {
        case "scan":
            let cameras = try await central.scan(duration: .seconds(min(timeoutSeconds, 10)))
            if cameras.isEmpty {
                print("No Fujifilm cameras found over Bluetooth. Wake the camera on the shooting display.")
                return
            }
            for camera in cameras {
                let kindLabel: String
                switch camera.kind {
                case .basic: kindLabel = "basic"
                case .secure: kindLabel = "secure"
                }
                print("\(TerminalText.escaped(camera.name)) id=\(camera.id.uuidString) rssi=\(camera.rssi) kind=\(kindLabel)")
            }

        case "info":
            let (camera, peripheral) = try await central.scanFirst(timeout: .seconds(timeoutSeconds))
            let adapter = try await central.connect(peripheral)
            let driver = FujiBLEDriver(peripheral: adapter, trace: { line in
                if verbose { print("ble: \(line)") }
            })
            try await driver.pair(kind: camera.kind, clientName: clientName)
            let info = try await driver.cameraInfo()
            let backup = try await driver.supportsNativeBackup()
            print("Name: \(TerminalText.escaped(info.name ?? camera.name))")
            if let serial = info.serial { print("Serial: \(TerminalText.escaped(serial))") }
            if let firmware = info.firmware { print("Firmware: \(TerminalText.escaped(firmware))") }
            if let lens = info.lensName { print("Lens: \(TerminalText.escaped(lens))") }
            if let lensFW = info.lensFirmware { print("Lens Firmware: \(TerminalText.escaped(lensFW))") }
            print("Native BLE Backup Characteristics: \(backup ? "present" : "absent")")

        case "handoff":
            let function: FujiBLE.LaunchFunction = arguments.contains("--remote") ? .remoteShooting : .imageBrowsing
            let holdSeconds = Double(option("--hold") ?? "180") ?? 180
            let (camera, peripheral) = try await central.scanFirst(timeout: .seconds(timeoutSeconds))
            print("Found \(TerminalText.escaped(camera.name)) (RSSI \(camera.rssi))")
            fflush(nil)
            let adapter = try await central.connect(peripheral)
            let driver = FujiBLEDriver(peripheral: adapter, trace: { line in
                if verbose { print("ble: \(line)") }
            })
            try await driver.pair(kind: camera.kind, clientName: clientName)
            let credentials = try await driver.handoff(function: function, timeout: .seconds(timeoutSeconds))
            print("Mode: \(function == .remoteShooting ? "remote (04 00)" : "gallery (03 00)")")
            print("SSID: \(credentials.ssid)")
            if let passphrase = credentials.passphrase {
                print("Password: \(passphrase)")
            }
            print("AP Ready: \(credentials.readinessTimedOut ? "timed out (may still be starting)" : "yes")")
            fflush(nil)
            if holdSeconds > 0 {
                print("Holding BLE link for \(Int(holdSeconds))s so camera Wi-Fi stays active (Ctrl-C to exit)...")
                fflush(nil)
                try await Task.sleep(for: .seconds(holdSeconds))
            }

        default:
            break
        }
    }
}
#else
enum MacBluetoothCLI {
    static func run(arguments: [String]) async throws {
        throw PTPError.malformed("Bluetooth commands require macOS CoreBluetooth")
    }
}
#endif
