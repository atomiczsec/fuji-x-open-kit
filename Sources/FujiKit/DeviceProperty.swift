import Foundation

public enum PTPDataType: UInt16, Codable, Hashable, Sendable {
    case int8 = 0x0001
    case uint8 = 0x0002
    case int16 = 0x0003
    case uint16 = 0x0004
    case int32 = 0x0005
    case uint32 = 0x0006
    case int64 = 0x0007
    case uint64 = 0x0008
    case string = 0xFFFF
}

public enum PTPPropertyValue: Equatable, Hashable, Codable, Sendable {
    case int8(Int8)
    case uint8(UInt8)
    case int16(Int16)
    case uint16(UInt16)
    case int32(Int32)
    case uint32(UInt32)
    case int64(Int64)
    case uint64(UInt64)
    case string(String)

    public var dataType: PTPDataType {
        switch self {
        case .int8: return .int8
        case .uint8: return .uint8
        case .int16: return .int16
        case .uint16: return .uint16
        case .int32: return .int32
        case .uint32: return .uint32
        case .int64: return .int64
        case .uint64: return .uint64
        case .string: return .string
        }
    }

    public var intValue: Int? {
        switch self {
        case .int8(let v): return Int(v)
        case .uint8(let v): return Int(v)
        case .int16(let v): return Int(v)
        case .uint16(let v): return Int(v)
        case .int32(let v): return Int(v)
        case .uint32(let v): return Int(v)
        case .int64(let v): return Int(exactly: v)
        case .uint64(let v): return Int(exactly: v)
        case .string: return nil
        }
    }

    public var uint32Value: UInt32? {
        switch self {
        case .uint8(let v): return UInt32(v)
        case .uint16(let v): return UInt32(v)
        case .uint32(let v): return v
        case .int8(let v) where v >= 0: return UInt32(v)
        case .int16(let v) where v >= 0: return UInt32(v)
        case .int32(let v) where v >= 0: return UInt32(v)
        case .int64(let v): return UInt32(exactly: v)
        case .uint64(let v): return UInt32(exactly: v)
        default: return nil
        }
    }

    public func encoded() -> Data {
        var data = Data()
        append(to: &data)
        return data
    }

    public func append(to data: inout Data) {
        switch self {
        case .int8(let v): data.appendLE(v)
        case .uint8(let v): data.appendLE(v)
        case .int16(let v): data.appendLE(v)
        case .uint16(let v): data.appendLE(v)
        case .int32(let v): data.appendLE(v)
        case .uint32(let v): data.appendLE(v)
        case .int64(let v): data.appendLE(v)
        case .uint64(let v): data.appendLE(v)
        case .string(let v): data.appendPTPString(v)
        }
    }

    public static func decode(from reader: inout DatasetReader, dataType: PTPDataType) throws -> PTPPropertyValue {
        switch dataType {
        case .int8: return .int8(try reader.read(Int8.self))
        case .uint8: return .uint8(try reader.read(UInt8.self))
        case .int16: return .int16(try reader.read(Int16.self))
        case .uint16: return .uint16(try reader.read(UInt16.self))
        case .int32: return .int32(try reader.read(Int32.self))
        case .uint32: return .uint32(try reader.read(UInt32.self))
        case .int64: return .int64(try reader.read(Int64.self))
        case .uint64: return .uint64(try reader.read(UInt64.self))
        case .string: return .string(try reader.string())
        }
    }

    public static func decode(data: Data, dataType: PTPDataType) throws -> PTPPropertyValue {
        var reader = DatasetReader(data)
        return try decode(from: &reader, dataType: dataType)
    }

    public static func integer(_ value: Int, as dataType: PTPDataType) -> PTPPropertyValue? {
        switch dataType {
        case .int8: return Int8(exactly: value).map { .int8($0) }
        case .uint8: return UInt8(exactly: value).map { .uint8($0) }
        case .int16: return Int16(exactly: value).map { .int16($0) }
        case .uint16: return UInt16(exactly: value).map { .uint16($0) }
        case .int32: return Int32(exactly: value).map { .int32($0) }
        case .uint32: return UInt32(exactly: value).map { .uint32($0) }
        case .int64: return .int64(Int64(value))
        case .uint64: return UInt64(exactly: value).map { .uint64($0) }
        case .string: return nil
        }
    }
}

public enum DevicePropertyForm: Equatable, Codable, Sendable {
    case none
    case range(minimum: PTPPropertyValue, maximum: PTPPropertyValue, step: PTPPropertyValue)
    case enumeration([PTPPropertyValue])
}

public struct DevicePropertyDescription: Equatable, Codable, Sendable {
    public let code: UInt16
    public let dataType: PTPDataType
    public let isWritable: Bool
    public let factoryDefault: PTPPropertyValue
    public let currentValue: PTPPropertyValue
    public let form: DevicePropertyForm

    public init(
        code: UInt16,
        dataType: PTPDataType,
        isWritable: Bool,
        factoryDefault: PTPPropertyValue,
        currentValue: PTPPropertyValue,
        form: DevicePropertyForm
    ) {
        self.code = code
        self.dataType = dataType
        self.isWritable = isWritable
        self.factoryDefault = factoryDefault
        self.currentValue = currentValue
        self.form = form
    }

    public init(data: Data) throws {
        var reader = DatasetReader(data)
        code = try reader.read(UInt16.self)
        let rawType = try reader.read(UInt16.self)
        guard let parsedType = PTPDataType(rawValue: rawType) else {
            throw PTPError.malformed("Unsupported PTP data type \(String(rawType, radix: 16))")
        }
        dataType = parsedType
        let getSet = try reader.read(UInt8.self)
        isWritable = getSet != 0
        factoryDefault = try PTPPropertyValue.decode(from: &reader, dataType: parsedType)
        currentValue = try PTPPropertyValue.decode(from: &reader, dataType: parsedType)
        let formFlag = try reader.read(UInt8.self)
        switch formFlag {
        case 0:
            form = .none
        case 1:
            let minimum = try PTPPropertyValue.decode(from: &reader, dataType: parsedType)
            let maximum = try PTPPropertyValue.decode(from: &reader, dataType: parsedType)
            let step = try PTPPropertyValue.decode(from: &reader, dataType: parsedType)
            form = .range(minimum: minimum, maximum: maximum, step: step)
        case 2:
            let count = Int(try reader.read(UInt16.self))
            var values: [PTPPropertyValue] = []
            values.reserveCapacity(count)
            for _ in 0..<count {
                values.append(try PTPPropertyValue.decode(from: &reader, dataType: parsedType))
            }
            form = .enumeration(values)
        default:
            throw PTPError.malformed("Unknown PTP form flag \(formFlag)")
        }
    }

    public func encoded() -> Data {
        var data = Data()
        data.appendLE(code)
        data.appendLE(dataType.rawValue)
        data.appendLE(UInt8(isWritable ? 1 : 0))
        factoryDefault.append(to: &data)
        currentValue.append(to: &data)
        switch form {
        case .none:
            data.appendLE(UInt8(0))
        case .range(let minimum, let maximum, let step):
            data.appendLE(UInt8(1))
            minimum.append(to: &data)
            maximum.append(to: &data)
            step.append(to: &data)
        case .enumeration(let values):
            data.appendLE(UInt8(2))
            data.appendLE(UInt16(values.count))
            for value in values {
                value.append(to: &data)
            }
        }
        return data
    }

    public var allowedValues: [PTPPropertyValue] {
        switch form {
        case .none:
            return [currentValue]
        case .enumeration(let values):
            return values
        case .range(let minimum, let maximum, let step):
            guard let minInt = minimum.intValue,
                  let maxInt = maximum.intValue,
                  let stepInt = step.intValue,
                  stepInt > 0,
                  maxInt >= minInt
            else { return [currentValue] }
            let count = (maxInt - minInt) / stepInt + 1
            guard count <= 256 else { return [minimum, currentValue, maximum] }
            return (0..<count).compactMap { index in
                PTPPropertyValue.integer(minInt + index * stepInt, as: dataType)
            }
        }
    }

    public func accepts(_ value: PTPPropertyValue) -> Bool {
        guard value.dataType == dataType else { return false }
        switch form {
        case .none:
            return true
        case .enumeration(let values):
            return values.contains(value)
        case .range(let minimum, let maximum, let step):
            guard let v = value.intValue,
                  let lo = minimum.intValue,
                  let hi = maximum.intValue,
                  let st = step.intValue,
                  st > 0
            else { return false }
            return v >= lo && v <= hi && (v - lo) % st == 0
        }
    }

    public func updatingValue(_ value: PTPPropertyValue) -> DevicePropertyDescription {
        DevicePropertyDescription(
            code: code,
            dataType: dataType,
            isWritable: isWritable,
            factoryDefault: factoryDefault,
            currentValue: value,
            form: form
        )
    }

    public static func parseFujiBulkDescriptors(_ data: Data) -> [UInt16: DevicePropertyDescription] {
        guard data.count >= 4, let count = try? data.integer(at: 0, as: UInt32.self) else {
            return [:]
        }
        var offset = 4
        var result: [UInt16: DevicePropertyDescription] = [:]
        for _ in 0..<count {
            guard offset + 4 <= data.count,
                  let entryLength = try? data.integer(at: offset, as: UInt32.self),
                  entryLength >= 4
            else { break }
            let end = offset + Int(entryLength)
            guard end <= data.count else { break }
            let body = Data(data[(offset + 4)..<end])
            if let desc = try? DevicePropertyDescription(data: body) {
                result[desc.code] = desc
            }
            offset = end
        }
        return result
    }

    public static func encodeFujiBulkDescriptors(_ descriptions: [DevicePropertyDescription]) -> Data {
        var data = Data()
        data.appendLE(UInt32(descriptions.count))
        for desc in descriptions {
            let encoded = desc.encoded()
            data.appendLE(UInt32(encoded.count + 4))
            data.append(encoded)
        }
        return data
    }
}

public struct CameraEvent: Equatable, Hashable, Sendable {
    public let propertyCode: UInt16
    public let value: UInt32

    public init(propertyCode: UInt16, value: UInt32) {
        self.propertyCode = propertyCode
        self.value = value
    }
}

public enum WhiteBalancePreset: UInt16, CaseIterable, Codable, Sendable {
    case auto = 2
    case daylight = 4
    case fluorescent1 = 5
    case tungsten = 6
    case shade = 0x8001
    case fluorescent2 = 0x8002
    case fluorescent3 = 0x8003
    case custom1 = 0x8004
    case custom2 = 0x8005
    case custom3 = 0x8006
    case kelvin = 0x8007
    case underwater = 0x8008
    case ambiencePriority = 0x8009
    case whitePriority = 0x800a

    public var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .daylight: return "Daylight"
        case .fluorescent1: return "Fluorescent 1"
        case .fluorescent2: return "Fluorescent 2"
        case .fluorescent3: return "Fluorescent 3"
        case .tungsten: return "Incandescent"
        case .shade: return "Shade"
        case .custom1: return "Custom 1"
        case .custom2: return "Custom 2"
        case .custom3: return "Custom 3"
        case .kelvin: return "Color Temp (K)"
        case .underwater: return "Underwater"
        case .ambiencePriority: return "Auto (Ambience)"
        case .whitePriority: return "Auto (White)"
        }
    }
}

public enum FilmSimulationPreset: UInt16, CaseIterable, Codable, Sendable {
    case provia = 1
    case velvia = 2
    case astia = 3
    case monochrome = 4
    case sepia = 5
    case proNegHi = 6
    case proNegStd = 7
    case classicChrome = 8
    case acros = 9
    case eterna = 10
    case classicNeg = 11
    case eternaBleachBypass = 12
    case nostalgicNeg = 13
    case realaAce = 14

    public var displayName: String {
        switch self {
        case .provia: return "Provia / Standard"
        case .velvia: return "Velvia / Vivid"
        case .astia: return "Astia / Soft"
        case .monochrome: return "Monochrome"
        case .sepia: return "Sepia"
        case .proNegHi: return "PRO Neg. Hi"
        case .proNegStd: return "PRO Neg. Std"
        case .classicChrome: return "Classic Chrome"
        case .acros: return "ACROS"
        case .eterna: return "ETERNA / Cinema"
        case .classicNeg: return "Classic Neg."
        case .eternaBleachBypass: return "ETERNA Bleach Bypass"
        case .nostalgicNeg: return "Nostalgic Neg."
        case .realaAce: return "REALA ACE"
        }
    }
}

public enum ExposureValueFormatter {
    public static let autoISOFlag: UInt32 = 0xFFFF

    public static func format(code: UInt16, value: PTPPropertyValue) -> String {
        switch code {
        case PTPPropertyCode.exposureIndex.rawValue, FujiPropertyCode.exposureIndex.rawValue:
            return formatISO(value)
        case PTPPropertyCode.exposureTime.rawValue:
            return formatShutterSpeed(value)
        case PTPPropertyCode.fNumber.rawValue:
            return formatAperture(value)
        case PTPPropertyCode.exposureBiasCompensation.rawValue:
            return formatExposureBias(value)
        case PTPPropertyCode.whiteBalance.rawValue:
            if let raw = value.uint32Value, let wb = WhiteBalancePreset(rawValue: UInt16(clamping: raw)) {
                return wb.displayName
            }
            return value.intValue.map { "WB \($0)" } ?? "-"
        case FujiPropertyCode.filmSimulation.rawValue:
            if let raw = value.uint32Value, let sim = FilmSimulationPreset(rawValue: UInt16(clamping: raw)) {
                return sim.displayName
            }
            return value.intValue.map { "Sim \($0)" } ?? "-"
        case FujiPropertyCode.autoISOSlot.rawValue:
            return formatAutoISOSlot(value)
        case FujiPropertyCode.autoISO1Base.rawValue,
             FujiPropertyCode.autoISO2Base.rawValue,
             FujiPropertyCode.autoISO3Base.rawValue,
             FujiPropertyCode.autoISO1Max.rawValue,
             FujiPropertyCode.autoISO2Max.rawValue,
             FujiPropertyCode.autoISO3Max.rawValue:
            return formatISO(value)
        case FujiPropertyCode.autoISO1MinShutter.rawValue,
             FujiPropertyCode.autoISO2MinShutter.rawValue,
             FujiPropertyCode.autoISO3MinShutter.rawValue:
            return formatMinShutterSpeed(value)
        case PTPPropertyCode.exposureProgramMode.rawValue:
            return formatExposureProgram(value)
        case PTPPropertyCode.exposureMeteringMode.rawValue:
            return formatMetering(value)
        case PTPPropertyCode.focusMode.rawValue:
            return formatFocusMode(value)
        default:
            if case .string(let text) = value { return text }
            return value.intValue.map(String.init) ?? "-"
        }
    }

    public static func formatISO(_ value: PTPPropertyValue) -> String {
        guard let raw = value.uint32Value else { return "-" }
        if raw == autoISOFlag || raw == 0xFFFF_FFFF { return "AUTO" }
        if raw == 0x8000_0001 { return "AUTO1" }
        if raw == 0x8000_0002 { return "AUTO2" }
        if raw == 0x8000_0003 { return "AUTO3" }
        if (raw & 0x8000_0000) != 0 {
            return "AUTO (\(raw & 0x7FFF_FFFF))"
        }
        if (raw & 0x4000_0000) != 0 {
            return "ISO \(raw & 0x3FFF_FFFF)"
        }
        return "ISO \(raw)"
    }

    public static func formatAutoISOSlot(_ value: PTPPropertyValue) -> String {
        switch value.intValue {
        case 1: return "AUTO1"
        case 2: return "AUTO2"
        case 3: return "AUTO3"
        default: return "Manual"
        }
    }

    public static func formatShutterSpeed(_ value: PTPPropertyValue) -> String {
        guard let raw = value.uint32Value, raw > 0 else { return "AUTO" }
        if raw >= 10_000 {
            let seconds = Double(raw) / 10_000.0
            if abs(seconds.rounded() - seconds) < 0.05 {
                return "\(Int(seconds.rounded()))\""
            }
            return String(format: "%.1f\"", seconds)
        }
        let denominator = Int((10_000.0 / Double(raw)).rounded())
        return "1/\(max(1, denominator))s"
    }

    public static func formatMinShutterSpeed(_ value: PTPPropertyValue) -> String {
        guard let raw = value.uint32Value else { return "AUTO" }
        if raw == 0 || raw == 0xFFFF { return "AUTO" }
        return formatShutterSpeed(value)
    }

    public static func formatAperture(_ value: PTPPropertyValue) -> String {
        guard let raw = value.intValue, raw > 0 else { return "AUTO" }
        let fStop = Double(raw) / 100.0
        if abs((fStop * 10).rounded() - fStop * 10) < 0.05 {
            if abs(fStop.rounded() - fStop) < 0.05 {
                return "f/\(Int(fStop.rounded()))"
            }
            return String(format: "f/%.1f", fStop)
        }
        return String(format: "f/%.2f", fStop)
    }

    public static func formatExposureBias(_ value: PTPPropertyValue) -> String {
        guard let raw = value.intValue else { return "0.0 EV" }
        if raw == 0 { return "0.0 EV" }
        let ev = Double(raw) / 1000.0
        return String(format: "%+.1f EV", ev)
    }

    public static func formatExposureProgram(_ value: PTPPropertyValue) -> String {
        switch value.intValue {
        case 1: return "Manual (M)"
        case 2: return "Program (P)"
        case 3: return "Aperture Priority (A)"
        case 4: return "Shutter Priority (S)"
        default: return value.intValue.map { "Mode \($0)" } ?? "-"
        }
    }

    public static func formatMetering(_ value: PTPPropertyValue) -> String {
        switch value.intValue {
        case 1: return "Average"
        case 2: return "Center-Weighted"
        case 3: return "Multi"
        case 4: return "Spot"
        default: return value.intValue.map { "Metering \($0)" } ?? "-"
        }
    }

    public static func formatFocusMode(_ value: PTPPropertyValue) -> String {
        switch value.intValue {
        case 1: return "Manual (MF)"
        case 2: return "AF-S"
        case 3: return "AF-C"
        default: return value.intValue.map { "Focus \($0)" } ?? "-"
        }
    }

    public static func propertyName(for code: UInt16) -> String {
        switch code {
        case PTPPropertyCode.batteryLevel.rawValue: return "Battery Level"
        case PTPPropertyCode.whiteBalance.rawValue: return "White Balance"
        case PTPPropertyCode.fNumber.rawValue: return "Aperture"
        case PTPPropertyCode.focusMode.rawValue: return "Focus Mode"
        case PTPPropertyCode.exposureMeteringMode.rawValue: return "Metering"
        case PTPPropertyCode.exposureTime.rawValue: return "Shutter Speed"
        case PTPPropertyCode.exposureProgramMode.rawValue: return "Exposure Mode"
        case PTPPropertyCode.exposureIndex.rawValue, FujiPropertyCode.exposureIndex.rawValue: return "ISO"
        case PTPPropertyCode.exposureBiasCompensation.rawValue: return "Exposure Comp."
        case PTPPropertyCode.stillCaptureMode.rawValue: return "Drive Mode"
        case FujiPropertyCode.filmSimulation.rawValue: return "Film Simulation"
        case FujiPropertyCode.imageQuality.rawValue: return "Image Quality"
        case FujiPropertyCode.autoISOSlot.rawValue: return "Auto ISO Bank"
        case FujiPropertyCode.autoISO1Base.rawValue: return "AUTO1 Default ISO"
        case FujiPropertyCode.autoISO1Max.rawValue: return "AUTO1 Max ISO"
        case FujiPropertyCode.autoISO1MinShutter.rawValue: return "AUTO1 Min Shutter"
        case FujiPropertyCode.autoISO2Base.rawValue: return "AUTO2 Default ISO"
        case FujiPropertyCode.autoISO2Max.rawValue: return "AUTO2 Max ISO"
        case FujiPropertyCode.autoISO2MinShutter.rawValue: return "AUTO2 Min Shutter"
        case FujiPropertyCode.autoISO3Base.rawValue: return "AUTO3 Default ISO"
        case FujiPropertyCode.autoISO3Max.rawValue: return "AUTO3 Max ISO"
        case FujiPropertyCode.autoISO3MinShutter.rawValue: return "AUTO3 Min Shutter"
        default: return String(format: "0x%04X", code)
        }
    }
}
