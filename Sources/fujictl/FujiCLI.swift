import Foundation
import FujiCameraSimulator
import FujiKit

#if canImport(Glibc)
    import Glibc
#else
    import Darwin
#endif

@main struct FujiCLI {
    static func main() async {
        do {
            try await run()
        } catch {
            print("error: \(error)")
            exit(1)
        }
    }

    static func run() async throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        func option(_ name: String) -> String? {
            guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else {
                return nil
            }
            return arguments[index + 1]
        }
        guard let command = arguments.first,
            ["simulate", "probe", "info", "list", "get", "props", "set-prop", "probe-caps", "ble"].contains(command)
        else {
            print(
                "fujictl simulate|probe|info|list|get <handle>|props|set-prop <hex-code> <int-value>|probe-caps|ble <scan|info|handoff> [--host IPv4] [--port N] [--output path] [--objects directory] [--xapp] [--remote] [--trace]"
            )
            return
        }
        if command == "ble" {
            try await MacBluetoothCLI.run(arguments: Array(arguments.dropFirst()))
            return
        }
        let host = option("--host") ?? "192.168.0.1"
        guard let port = UInt16(option("--port") ?? "55740") else {
            throw PTPError.malformed("Invalid port")
        }
        if command == "simulate" {
            var configuration: FujiCameraSimulator.Configuration
            if let directory = option("--objects") {
                configuration = try .init(objectsDirectory: URL(fileURLWithPath: directory))
            } else {
                configuration = .init()
            }
            configuration.xApp = arguments.contains("--xapp")
            let simulator = FujiCameraSimulator(configuration: configuration)
            let listener = try SocketListener(port: port)
            print("Fuji simulator listening on 127.0.0.1:\(listener.port)")
            fflush(nil)
            while true {
                let transport = try await listener.accept()
                Task {
                    do {
                        try await simulator.serve(transport: transport)
                    } catch {
                        print("simulator: \(error)")
                    }
                }
            }
        }
        if command == "probe" {
            let cameras = await CameraDiscovery(
                hosts: [host], includeDefaultGateway: false, port: port
            ).discover()
            for camera in cameras {
                print("TCP candidate \(camera.host):\(camera.port) (identity not verified)")
            }
            if cameras.isEmpty {
                print("No cameras found")
            }
            return
        }
        let transport = try await SocketTransport.connect(host: host, port: port)
        let session = CameraSession(transport: transport, trace: { line in
            if arguments.contains("--trace") {
                print("trace: \(line)")
            }
        })
        let stream = await session.telemetry()
        let printer = Task {
            for await telemetry in stream {
                print(
                    String(
                        format: "telemetry %@ in=%llu out=%llu rtt=%.3fs rate=%.0fB/s",
                        telemetry.state.rawValue, telemetry.bytesIn, telemetry.bytesOut,
                        telemetry.lastRoundTripTime,
                        telemetry.bytesPerSecond))
            }
        }
        do {
            let mode: CameraSession.InitializationMode
            if arguments.contains("--remote") {
                mode = .remoteShooting
            } else if arguments.contains("--xapp") {
                mode = .bluetoothXApp
            } else {
                mode = .wirelessCommunication
            }
            try await session.connect(mode: mode)
            switch command {
            case "info":
                let info = try await session.getDeviceInfo(fallbackModel: "Fujifilm Camera")
                print(
                    "\(TerminalText.escaped(info.manufacturer)) \(TerminalText.escaped(info.model)) firmware=\(TerminalText.escaped(info.version)) serial=\(TerminalText.escaped(info.serialNumber))"
                )
                if let battery = try? await session.reportedBatteryLevel() {
                    print("Battery: \(battery)%")
                }
                if let storageIDs = try? await session.getStorageIDs() {
                    for id in storageIDs {
                        let storage = try await session.getStorageInfo(id)
                        print(
                            "Storage \(id): \(TerminalText.escaped(storage.description)), \(storage.freeSpace)/\(storage.capacity) bytes free"
                        )
                    }
                }
            case "list":
                for handle in try await session.getObjectHandles() {
                    let info = try await session.getObjectInfo(handle)
                    print("\(handle) \(TerminalText.escaped(info.filename)) \(info.size) bytes")
                }
            case "get":
                guard arguments.count > 1, let handle = UInt32(arguments[1]) else {
                    throw PTPError.malformed("Expected numeric handle")
                }
                let path = option("--output") ?? "object-\(handle).bin"
                let sink = try DownloadSink(path: path)
                do {
                    try await session.getObject(handle) {
                        try await sink.write($0)
                    }
                    try await sink.commit()
                } catch {
                    await sink.abort()
                    throw error
                }
                print("Saved \(await sink.count) bytes to \(path)")
            case "props":
                let info = try await session.getDeviceInfo(fallbackModel: "Fujifilm Camera")
                let codes = info.devicePropertiesSupported.isEmpty
                    ? PTPPropertyCode.allCases.map(\.rawValue) + FujiPropertyCode.allCases.map(\.rawValue)
                    : info.devicePropertiesSupported
                let descriptions = try await session.batchPropertyDescriptions(codes)
                for code in descriptions.keys.sorted() {
                    guard let desc = descriptions[code] else { continue }
                    let formatted = ExposureValueFormatter.format(code: code, value: desc.currentValue)
                    let rw = desc.isWritable ? "rw" : "ro"
                    print(
                        String(
                            format: "0x%04X %-20@ [%@] %@ (options=%d)",
                            code,
                            ExposureValueFormatter.propertyName(for: code) as NSString,
                            rw,
                            formatted,
                            desc.allowedValues.count
                        )
                    )
                }
            case "set-prop":
                guard arguments.count > 2,
                      let code = parseHexOrInt(arguments[1]),
                      let rawValue = Int(arguments[2])
                else {
                    throw PTPError.malformed("Expected set-prop <hex-code> <int-value>")
                }
                let desc = try await session.getPropertyDescription(code)
                guard let typed = PTPPropertyValue.integer(rawValue, as: desc.dataType) else {
                    throw PTPError.malformed("Value does not fit \(desc.dataType)")
                }
                try await session.setPropertyValue(code, value: typed)
                print("Updated 0x\(String(code, radix: 16)) to \(ExposureValueFormatter.format(code: code, value: typed))")
            case "probe-caps":
                let info = try await session.getDeviceInfo(fallbackModel: "Fujifilm Camera")
                let probeCodes = Array(Set(
                    info.devicePropertiesSupported
                    + PTPPropertyCode.allCases.map(\.rawValue)
                    + FujiPropertyCode.allCases.map(\.rawValue)
                )).sorted()
                let descriptions = try await session.batchPropertyDescriptions(probeCodes)
                let report = CapabilityProbeReport(device: info, descriptions: descriptions)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(report)
                if let output = option("--output") {
                    try data.write(to: URL(fileURLWithPath: output))
                    print("Wrote capability report (\(descriptions.count) properties) to \(output)")
                } else if let text = String(data: data, encoding: .utf8) {
                    print(text)
                }
            default:
                break
            }
            try await session.close()
            await printer.value
        } catch {
            try? await session.close()
            printer.cancel()
            throw error
        }
    }

    private static func parseHexOrInt(_ text: String) -> UInt16? {
        if text.lowercased().hasPrefix("0x") {
            return UInt16(text.dropFirst(2), radix: 16)
        }
        return UInt16(text)
    }
}

private struct CapabilityProbeReport: Encodable {
    let device: DeviceInfo
    let properties: [String: DevicePropertyDescription]

    init(device: DeviceInfo, descriptions: [UInt16: DevicePropertyDescription]) {
        self.device = device
        var mapped: [String: DevicePropertyDescription] = [:]
        for (code, desc) in descriptions {
            mapped[String(format: "0x%04X", code)] = desc
        }
        self.properties = mapped
    }
}
