import Foundation

public enum ExposureEnvironment: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case sunny
    case overcast
    case indoor
    case night
    case action
    case portrait
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sunny: return "Sunny"
        case .overcast: return "Overcast"
        case .indoor: return "Indoor"
        case .night: return "Night"
        case .action: return "Action"
        case .portrait: return "Portrait"
        case .custom: return "Custom"
        }
    }

    public var symbolName: String {
        switch self {
        case .sunny: return "sun.max.fill"
        case .overcast: return "cloud.fill"
        case .indoor: return "lamp.desk.fill"
        case .night: return "moon.stars.fill"
        case .action: return "figure.run"
        case .portrait: return "person.crop.rectangle.fill"
        case .custom: return "slider.horizontal.3"
        }
    }
}

public struct PresetSkipReason: Equatable, Hashable, Sendable {
    public let code: UInt16
    public let name: String
    public let reason: String

    public init(code: UInt16, name: String, reason: String) {
        self.code = code
        self.name = name
        self.reason = reason
    }
}

public struct PresetApplyPlan: Equatable, Sendable {
    public let writes: [(code: UInt16, value: PTPPropertyValue)]
    public let unchanged: [UInt16]
    public let skipped: [PresetSkipReason]

    public init(
        writes: [(code: UInt16, value: PTPPropertyValue)],
        unchanged: [UInt16],
        skipped: [PresetSkipReason]
    ) {
        self.writes = writes
        self.unchanged = unchanged
        self.skipped = skipped
    }

    public static func == (lhs: PresetApplyPlan, rhs: PresetApplyPlan) -> Bool {
        lhs.unchanged == rhs.unchanged
            && lhs.skipped == rhs.skipped
            && lhs.writes.count == rhs.writes.count
            && zip(lhs.writes, rhs.writes).allSatisfy { $0.code == $1.code && $0.value == $1.value }
    }
}

public struct PresetApplyResult: Equatable, Sendable {
    public let applied: [UInt16]
    public let unchanged: [UInt16]
    public let skipped: [PresetSkipReason]
    public let failed: [PresetSkipReason]

    public init(
        applied: [UInt16],
        unchanged: [UInt16],
        skipped: [PresetSkipReason],
        failed: [PresetSkipReason]
    ) {
        self.applied = applied
        self.unchanged = unchanged
        self.skipped = skipped
        self.failed = failed
    }

    public var summary: String {
        var parts: [String] = []
        if !applied.isEmpty {
            parts.append("Applied \(applied.count) \(applied.count == 1 ? "setting" : "settings")")
        } else if !unchanged.isEmpty && skipped.isEmpty && failed.isEmpty {
            parts.append("Camera already matches preset")
        }
        let ignoredCount = skipped.count + failed.count
        if ignoredCount > 0 {
            parts.append("Skipped \(ignoredCount)")
        }
        return parts.isEmpty ? "No matching camera settings" : parts.joined(separator: " · ")
    }
}

public struct ExposurePreset: Identifiable, Equatable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var environment: ExposureEnvironment
    public var notes: String
    public var iso: UInt16?
    public var autoISOSlot: AutoISOSlot?
    public var shutterSpeed: UInt32?
    public var aperture: UInt16?
    public var exposureBias: Int16?
    public var whiteBalance: WhiteBalancePreset?
    public var filmSimulation: FilmSimulationPreset?
    public var isBuiltIn: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        environment: ExposureEnvironment,
        notes: String = "",
        iso: UInt16? = nil,
        autoISOSlot: AutoISOSlot? = nil,
        shutterSpeed: UInt32? = nil,
        aperture: UInt16? = nil,
        exposureBias: Int16? = nil,
        whiteBalance: WhiteBalancePreset? = nil,
        filmSimulation: FilmSimulationPreset? = nil,
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.environment = environment
        self.notes = notes
        self.iso = iso
        self.autoISOSlot = autoISOSlot
        self.shutterSpeed = shutterSpeed
        self.aperture = aperture
        self.exposureBias = exposureBias
        self.whiteBalance = whiteBalance
        self.filmSimulation = filmSimulation
        self.isBuiltIn = isBuiltIn
    }

    public var targetProperties: [(UInt16, Int)] {
        var list: [(UInt16, Int)] = []
        if let autoISOSlot {
            list.append((FujiPropertyCode.autoISOSlot.rawValue, Int(autoISOSlot.rawValue)))
        }
        if let iso {
            list.append((PTPPropertyCode.exposureIndex.rawValue, Int(iso)))
        }
        if let shutterSpeed {
            list.append((PTPPropertyCode.exposureTime.rawValue, Int(shutterSpeed)))
        }
        if let aperture {
            list.append((PTPPropertyCode.fNumber.rawValue, Int(aperture)))
        }
        if let exposureBias {
            list.append((PTPPropertyCode.exposureBiasCompensation.rawValue, Int(exposureBias)))
        }
        if let whiteBalance {
            list.append((PTPPropertyCode.whiteBalance.rawValue, Int(whiteBalance.rawValue)))
        }
        if let filmSimulation {
            list.append((FujiPropertyCode.filmSimulation.rawValue, Int(filmSimulation.rawValue)))
        }
        return list
    }

    public var summaryTags: [String] {
        var tags: [String] = []
        if let autoISOSlot, autoISOSlot != .manual {
            tags.append(autoISOSlot.displayName)
        } else if let iso {
            tags.append(ExposureValueFormatter.formatISO(.uint16(iso)))
        }
        if let shutterSpeed {
            tags.append(ExposureValueFormatter.formatShutterSpeed(.uint32(shutterSpeed)))
        }
        if let aperture {
            tags.append(ExposureValueFormatter.formatAperture(.uint16(aperture)))
        }
        if let exposureBias {
            tags.append(ExposureValueFormatter.formatExposureBias(.int16(exposureBias)))
        }
        if let whiteBalance {
            tags.append(whiteBalance.displayName)
        }
        if let filmSimulation {
            tags.append(filmSimulation.displayName)
        }
        return tags
    }

    public func applyPlan(
        against descriptions: [UInt16: DevicePropertyDescription],
        capability: CameraCapabilityProfile? = nil
    ) -> PresetApplyPlan {
        var writes: [(code: UInt16, value: PTPPropertyValue)] = []
        var unchanged: [UInt16] = []
        var skipped: [PresetSkipReason] = []

        for (code, rawTarget) in targetProperties {
            let name = ExposureValueFormatter.propertyName(for: code)
            guard let desc = descriptions[code] else {
                skipped.append(PresetSkipReason(code: code, name: name, reason: "Unsupported by camera"))
                continue
            }
            guard desc.isWritable else {
                let reason = capability?.dialGuidance(for: code) ?? "Read-only or locked by physical dial"
                skipped.append(PresetSkipReason(code: code, name: name, reason: reason))
                continue
            }
            guard let typed = PTPPropertyValue.integer(rawTarget, as: desc.dataType) else {
                skipped.append(PresetSkipReason(code: code, name: name, reason: "Incompatible value format"))
                continue
            }
            let resolved = Self.nearestAllowedValue(typed, in: desc)
            guard let finalValue = resolved else {
                skipped.append(PresetSkipReason(code: code, name: name, reason: "Value outside camera range"))
                continue
            }
            if finalValue == desc.currentValue {
                unchanged.append(code)
            } else {
                writes.append((code: code, value: finalValue))
            }
        }
        return PresetApplyPlan(writes: writes, unchanged: unchanged, skipped: skipped)
    }

    private static func nearestAllowedValue(_ target: PTPPropertyValue, in desc: DevicePropertyDescription) -> PTPPropertyValue? {
        if desc.accepts(target) { return target }
        guard let targetInt = target.intValue else { return nil }
        let candidates = desc.allowedValues.compactMap { candidate -> (PTPPropertyValue, Int)? in
            guard let intVal = candidate.intValue else { return nil }
            return (candidate, abs(intVal - targetInt))
        }
        return candidates.min(by: { $0.1 < $1.1 })?.0
    }

    public static func capture(
        name: String,
        environment: ExposureEnvironment = .custom,
        notes: String = "",
        from descriptions: [UInt16: DevicePropertyDescription]
    ) -> ExposurePreset {
        let iso = descriptions[PTPPropertyCode.exposureIndex.rawValue]?.currentValue.uint32Value
            .map { UInt16(clamping: $0) }
        let autoSlot = descriptions[FujiPropertyCode.autoISOSlot.rawValue]?.currentValue.uint32Value
            .flatMap { AutoISOSlot(rawValue: UInt16(clamping: $0)) }
        let shutter = descriptions[PTPPropertyCode.exposureTime.rawValue]?.currentValue.uint32Value
        let aperture = descriptions[PTPPropertyCode.fNumber.rawValue]?.currentValue.uint32Value
            .map { UInt16(clamping: $0) }
        let bias = descriptions[PTPPropertyCode.exposureBiasCompensation.rawValue]?.currentValue.intValue
            .map { Int16(clamping: $0) }
        let wb = descriptions[PTPPropertyCode.whiteBalance.rawValue]?.currentValue.uint32Value
            .flatMap { WhiteBalancePreset(rawValue: UInt16(clamping: $0)) }
        let film = descriptions[FujiPropertyCode.filmSimulation.rawValue]?.currentValue.uint32Value
            .flatMap { FilmSimulationPreset(rawValue: UInt16(clamping: $0)) }

        return ExposurePreset(
            name: name,
            environment: environment,
            notes: notes,
            iso: iso,
            autoISOSlot: autoSlot,
            shutterSpeed: shutter,
            aperture: aperture,
            exposureBias: bias,
            whiteBalance: wb,
            filmSimulation: film,
            isBuiltIn: false
        )
    }

    public static let defaults: [ExposurePreset] = [
        ExposurePreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111101")!,
            name: "Sunny Daylight",
            environment: .sunny,
            notes: "Crisp outdoor exposure with base ISO and daylight WB.",
            iso: 125,
            autoISOSlot: .auto1,
            shutterSpeed: 10,
            aperture: 800,
            exposureBias: -333,
            whiteBalance: .daylight,
            filmSimulation: .classicChrome,
            isBuiltIn: true
        ),
        ExposurePreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111102")!,
            name: "Overcast",
            environment: .overcast,
            notes: "Balanced exposure for soft cloud cover.",
            iso: 400,
            autoISOSlot: .auto1,
            shutterSpeed: 40,
            aperture: 400,
            exposureBias: 0,
            whiteBalance: .shade,
            filmSimulation: .provia,
            isBuiltIn: true
        ),
        ExposurePreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111103")!,
            name: "Indoor Ambient",
            environment: .indoor,
            notes: "Wide aperture with AUTO2 ISO for handheld indoor rooms.",
            iso: 1600,
            autoISOSlot: .auto2,
            shutterSpeed: 80,
            aperture: 200,
            exposureBias: 333,
            whiteBalance: .auto,
            filmSimulation: .classicNeg,
            isBuiltIn: true
        ),
        ExposurePreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111104")!,
            name: "Night Street",
            environment: .night,
            notes: "High ISO ceiling and wide open aperture for low light.",
            iso: 3200,
            autoISOSlot: .auto3,
            shutterSpeed: 167,
            aperture: 140,
            exposureBias: -666,
            whiteBalance: .tungsten,
            filmSimulation: .acros,
            isBuiltIn: true
        ),
        ExposurePreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111105")!,
            name: "Fast Action",
            environment: .action,
            notes: "High shutter speed with AUTO3 ISO to freeze motion.",
            iso: 800,
            autoISOSlot: .auto3,
            shutterSpeed: 10,
            aperture: 280,
            exposureBias: 0,
            whiteBalance: .auto,
            filmSimulation: .provia,
            isBuiltIn: true
        ),
        ExposurePreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111106")!,
            name: "Portrait",
            environment: .portrait,
            notes: "Shallow depth of field and soft skin tones.",
            iso: 200,
            autoISOSlot: .auto1,
            shutterSpeed: 40,
            aperture: 200,
            exposureBias: 333,
            whiteBalance: .daylight,
            filmSimulation: .astia,
            isBuiltIn: true
        )
    ]
}
