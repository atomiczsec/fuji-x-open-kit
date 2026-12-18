import Foundation

public enum AutoISOSlot: UInt16, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case manual = 0
    case auto1 = 1
    case auto2 = 2
    case auto3 = 3

    public var id: UInt16 { rawValue }

    public var displayName: String {
        switch self {
        case .manual: return "Manual"
        case .auto1: return "AUTO1"
        case .auto2: return "AUTO2"
        case .auto3: return "AUTO3"
        }
    }

    public static var autoBanks: [AutoISOSlot] { [.auto1, .auto2, .auto3] }

    public var basePropertyCode: FujiPropertyCode? {
        switch self {
        case .manual: return nil
        case .auto1: return .autoISO1Base
        case .auto2: return .autoISO2Base
        case .auto3: return .autoISO3Base
        }
    }

    public var maxPropertyCode: FujiPropertyCode? {
        switch self {
        case .manual: return nil
        case .auto1: return .autoISO1Max
        case .auto2: return .autoISO2Max
        case .auto3: return .autoISO3Max
        }
    }

    public var minShutterPropertyCode: FujiPropertyCode? {
        switch self {
        case .manual: return nil
        case .auto1: return .autoISO1MinShutter
        case .auto2: return .autoISO2MinShutter
        case .auto3: return .autoISO3MinShutter
        }
    }
}

public struct AutoISOProfile: Equatable, Hashable, Codable, Identifiable, Sendable {
    public var id: AutoISOSlot { slot }
    public let slot: AutoISOSlot
    public var defaultSensitivity: UInt16
    public var maxSensitivity: UInt16
    public var minShutterSpeed: UInt32

    public init(
        slot: AutoISOSlot,
        defaultSensitivity: UInt16,
        maxSensitivity: UInt16,
        minShutterSpeed: UInt32
    ) {
        self.slot = slot
        self.defaultSensitivity = defaultSensitivity
        self.maxSensitivity = maxSensitivity
        self.minShutterSpeed = minShutterSpeed
    }

    public var summary: String {
        let minShutter = ExposureValueFormatter.formatMinShutterSpeed(.uint32(minShutterSpeed))
        return "ISO \(defaultSensitivity)–\(maxSensitivity) · Min \(minShutter)"
    }
}

public struct AutoISOState: Equatable, Codable, Sendable {
    public var activeSlot: AutoISOSlot
    public var profiles: [AutoISOProfile]
    public var isSlotWritable: Bool
    public var areProfilesWritable: Bool

    public init(
        activeSlot: AutoISOSlot = .manual,
        profiles: [AutoISOProfile] = [],
        isSlotWritable: Bool = false,
        areProfilesWritable: Bool = false
    ) {
        self.activeSlot = activeSlot
        self.profiles = profiles
        self.isSlotWritable = isSlotWritable
        self.areProfilesWritable = areProfilesWritable
    }

    public func profile(for slot: AutoISOSlot) -> AutoISOProfile? {
        profiles.first { $0.slot == slot }
    }

    public static func extract(from descriptions: [UInt16: DevicePropertyDescription]) -> AutoISOState {
        let slotDesc = descriptions[FujiPropertyCode.autoISOSlot.rawValue]
        let activeSlot = slotDesc?.currentValue.uint32Value
            .flatMap { AutoISOSlot(rawValue: UInt16(clamping: $0)) } ?? .manual

        var profiles: [AutoISOProfile] = []
        var anyWritable = false
        for slot in AutoISOSlot.autoBanks {
            guard let baseCode = slot.basePropertyCode?.rawValue,
                  let maxCode = slot.maxPropertyCode?.rawValue,
                  let minShutterCode = slot.minShutterPropertyCode?.rawValue
            else { continue }
            let baseDesc = descriptions[baseCode]
            let maxDesc = descriptions[maxCode]
            let minDesc = descriptions[minShutterCode]
            guard baseDesc != nil || maxDesc != nil || minDesc != nil else { continue }
            if baseDesc?.isWritable == true || maxDesc?.isWritable == true || minDesc?.isWritable == true {
                anyWritable = true
            }
            let baseISO = UInt16(clamping: baseDesc?.currentValue.uint32Value ?? 125)
            let maxISO = UInt16(clamping: maxDesc?.currentValue.uint32Value ?? 3200)
            let minShutter = minDesc?.currentValue.uint32Value ?? 0
            profiles.append(
                AutoISOProfile(
                    slot: slot,
                    defaultSensitivity: baseISO,
                    maxSensitivity: maxISO,
                    minShutterSpeed: minShutter
                )
            )
        }
        return AutoISOState(
            activeSlot: activeSlot,
            profiles: profiles,
            isSlotWritable: slotDesc?.isWritable == true,
            areProfilesWritable: anyWritable
        )
    }

    public func pendingWrites(for updated: AutoISOProfile, descriptions: [UInt16: DevicePropertyDescription]) -> [(UInt16, PTPPropertyValue)] {
        var writes: [(UInt16, PTPPropertyValue)] = []
        if let code = updated.slot.basePropertyCode?.rawValue,
           let desc = descriptions[code],
           desc.isWritable,
           let typed = PTPPropertyValue.integer(Int(updated.defaultSensitivity), as: desc.dataType),
           typed != desc.currentValue {
            writes.append((code, typed))
        }
        if let code = updated.slot.maxPropertyCode?.rawValue,
           let desc = descriptions[code],
           desc.isWritable,
           let typed = PTPPropertyValue.integer(Int(updated.maxSensitivity), as: desc.dataType),
           typed != desc.currentValue {
            writes.append((code, typed))
        }
        if let code = updated.slot.minShutterPropertyCode?.rawValue,
           let desc = descriptions[code],
           desc.isWritable,
           let typed = PTPPropertyValue.integer(Int(updated.minShutterSpeed), as: desc.dataType),
           typed != desc.currentValue {
            writes.append((code, typed))
        }
        return writes
    }
}
