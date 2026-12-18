import Foundation

public struct DeviceInfo: Equatable, Codable, Sendable {
    public let manufacturer: String
    public let model: String
    public let version: String
    public let serialNumber: String
    public let operationsSupported: [UInt16]
    public let eventsSupported: [UInt16]
    public let devicePropertiesSupported: [UInt16]
    public let captureFormats: [UInt16]
    public let imageFormats: [UInt16]

    public init(
        model: String,
        manufacturer: String = "",
        version: String = "",
        serialNumber: String = "",
        operationsSupported: [UInt16] = [],
        eventsSupported: [UInt16] = [],
        devicePropertiesSupported: [UInt16] = [],
        captureFormats: [UInt16] = [],
        imageFormats: [UInt16] = []
    ) {
        self.model = model
        self.manufacturer = manufacturer
        self.version = version
        self.serialNumber = serialNumber
        self.operationsSupported = operationsSupported
        self.eventsSupported = eventsSupported
        self.devicePropertiesSupported = devicePropertiesSupported
        self.captureFormats = captureFormats
        self.imageFormats = imageFormats
    }

    public init(data: Data) throws {
        var reader = DatasetReader(data)
        _ = try reader.read(UInt16.self)
        _ = try reader.read(UInt32.self)
        _ = try reader.read(UInt16.self)
        _ = try reader.string()
        _ = try reader.read(UInt16.self)
        operationsSupported = try reader.array(UInt16.self)
        eventsSupported = try reader.array(UInt16.self)
        devicePropertiesSupported = try reader.array(UInt16.self)
        captureFormats = try reader.array(UInt16.self)
        imageFormats = try reader.array(UInt16.self)
        manufacturer = try reader.string()
        model = try reader.string()
        version = try reader.string()
        serialNumber = try reader.string()
    }

    public func supports(operation: OperationCode) -> Bool {
        operationsSupported.isEmpty || operationsSupported.contains(operation.rawValue)
    }

    public func supports(property code: UInt16) -> Bool {
        devicePropertiesSupported.contains(code)
    }
}
