import Foundation

public struct DialRestriction: Equatable, Hashable, Codable, Sendable {
    public let propertyCode: UInt16
    public let dialName: String
    public let requiredPosition: String
    public let guidance: String

    public init(propertyCode: UInt16, dialName: String, requiredPosition: String, guidance: String) {
        self.propertyCode = propertyCode
        self.dialName = dialName
        self.requiredPosition = requiredPosition
        self.guidance = guidance
    }
}

public struct CameraModelSpec: Equatable, Codable, Sendable {
    public let modelFamily: String
    public let matchPrefixes: [String]
    public let minimumXAppFirmware: String?
    public let supportsNativeBLEBackup: Bool
    public let hasDedicatedShutterDial: Bool
    public let hasDedicatedExposureCompDial: Bool
    public let hasDedicatedISODial: Bool
    public let hasAutoModeSwitch: Bool
    public let notes: [String]

    public init(
        modelFamily: String,
        matchPrefixes: [String],
        minimumXAppFirmware: String?,
        supportsNativeBLEBackup: Bool,
        hasDedicatedShutterDial: Bool,
        hasDedicatedExposureCompDial: Bool,
        hasDedicatedISODial: Bool,
        hasAutoModeSwitch: Bool,
        notes: [String]
    ) {
        self.modelFamily = modelFamily
        self.matchPrefixes = matchPrefixes
        self.minimumXAppFirmware = minimumXAppFirmware
        self.supportsNativeBLEBackup = supportsNativeBLEBackup
        self.hasDedicatedShutterDial = hasDedicatedShutterDial
        self.hasDedicatedExposureCompDial = hasDedicatedExposureCompDial
        self.hasDedicatedISODial = hasDedicatedISODial
        self.hasAutoModeSwitch = hasAutoModeSwitch
        self.notes = notes
    }

    public func dialRestriction(for code: UInt16) -> DialRestriction? {
        switch code {
        case PTPPropertyCode.exposureTime.rawValue where hasDedicatedShutterDial:
            return DialRestriction(
                propertyCode: code,
                dialName: "Shutter Speed Dial",
                requiredPosition: "T",
                guidance: "Set the top shutter speed dial to T to adjust shutter speed remotely."
            )
        case PTPPropertyCode.exposureBiasCompensation.rawValue where hasDedicatedExposureCompDial:
            return DialRestriction(
                propertyCode: code,
                dialName: "Exposure Compensation Dial",
                requiredPosition: "C",
                guidance: "Set the exposure compensation dial to C to adjust exposure bias remotely."
            )
        case PTPPropertyCode.exposureIndex.rawValue, FujiPropertyCode.exposureIndex.rawValue:
            if hasDedicatedISODial {
                return DialRestriction(
                    propertyCode: code,
                    dialName: "ISO Dial",
                    requiredPosition: "C",
                    guidance: "Set the ISO dial to C to change ISO remotely."
                )
            }
            if hasAutoModeSwitch {
                return DialRestriction(
                    propertyCode: code,
                    dialName: "AUTO Mode Selector",
                    requiredPosition: "Off",
                    guidance: "Switch off the top AUTO lever to change ISO remotely."
                )
            }
            return nil
        case PTPPropertyCode.fNumber.rawValue:
            return DialRestriction(
                propertyCode: code,
                dialName: "Lens Aperture Ring",
                requiredPosition: "A",
                guidance: "Set the lens aperture ring to A (or use an XC lens) to adjust aperture remotely."
            )
        case PTPPropertyCode.exposureProgramMode.rawValue:
            return DialRestriction(
                propertyCode: code,
                dialName: "Exposure Dials",
                requiredPosition: "Manual / A / T",
                guidance: "Exposure mode is controlled by the physical shutter and aperture dials."
            )
        default:
            return nil
        }
    }
}

public enum ModelCompatibilityDatabase {
    public static let knownModels: [CameraModelSpec] = [
        CameraModelSpec(
            modelFamily: "X-T30 III",
            matchPrefixes: ["X-T30 III", "X-T30III", "X-T30M3"],
            minimumXAppFirmware: "1.00",
            supportsNativeBLEBackup: true,
            hasDedicatedShutterDial: true,
            hasDedicatedExposureCompDial: true,
            hasDedicatedISODial: false,
            hasAutoModeSwitch: true,
            notes: [
                "Hardware-verified XApp Bluetooth-to-Wi-Fi workflow.",
                "Set Shutter Dial to T and Exposure Comp Dial to C for full remote control.",
                "AUTO mode lever overrides manual exposure controls when engaged."
            ]
        ),
        CameraModelSpec(
            modelFamily: "X-T30 II / X-T30",
            matchPrefixes: ["X-T30 II", "X-T30"],
            minimumXAppFirmware: "2.00",
            supportsNativeBLEBackup: true,
            hasDedicatedShutterDial: true,
            hasDedicatedExposureCompDial: true,
            hasDedicatedISODial: false,
            hasAutoModeSwitch: true,
            notes: [
                "Requires XApp-compatible firmware update for BLE backup/restore.",
                "Set Shutter Dial to T and Exposure Comp Dial to C for remote overrides."
            ]
        ),
        CameraModelSpec(
            modelFamily: "X-T5 / X-T4 / X-T3",
            matchPrefixes: ["X-T5", "X-T4", "X-T3"],
            minimumXAppFirmware: "2.00",
            supportsNativeBLEBackup: true,
            hasDedicatedShutterDial: true,
            hasDedicatedExposureCompDial: true,
            hasDedicatedISODial: true,
            hasAutoModeSwitch: false,
            notes: [
                "Dedicated ISO, Shutter, and Exposure Comp dials must be set to C/T for remote writes."
            ]
        ),
        CameraModelSpec(
            modelFamily: "X100VI / X100V",
            matchPrefixes: ["X100VI", "X100V"],
            minimumXAppFirmware: "1.00",
            supportsNativeBLEBackup: true,
            hasDedicatedShutterDial: true,
            hasDedicatedExposureCompDial: true,
            hasDedicatedISODial: true,
            hasAutoModeSwitch: false,
            notes: [
                "Fixed lens aperture ring must be set to A for remote aperture adjustment."
            ]
        ),
        CameraModelSpec(
            modelFamily: "X-S20 / X-S10",
            matchPrefixes: ["X-S20", "X-S10"],
            minimumXAppFirmware: "1.00",
            supportsNativeBLEBackup: true,
            hasDedicatedShutterDial: false,
            hasDedicatedExposureCompDial: false,
            hasDedicatedISODial: false,
            hasAutoModeSwitch: false,
            notes: [
                "PSAM mode dial allows command-dial remote exposure adjustments without dial-lock positions."
            ]
        ),
        CameraModelSpec(
            modelFamily: "X-H2 / X-H2S",
            matchPrefixes: ["X-H2S", "X-H2"],
            minimumXAppFirmware: "3.00",
            supportsNativeBLEBackup: true,
            hasDedicatedShutterDial: false,
            hasDedicatedExposureCompDial: false,
            hasDedicatedISODial: false,
            hasAutoModeSwitch: false,
            notes: [
                "Supports full command-dial remote control and XApp BLE backup/restore."
            ]
        ),
        CameraModelSpec(
            modelFamily: "GFX Series",
            matchPrefixes: ["GFX100", "GFX50"],
            minimumXAppFirmware: "2.00",
            supportsNativeBLEBackup: true,
            hasDedicatedShutterDial: false,
            hasDedicatedExposureCompDial: false,
            hasDedicatedISODial: false,
            hasAutoModeSwitch: false,
            notes: [
                "Medium-format GF lens aperture ring must be on A or C for remote aperture writes."
            ]
        )
    ]

    public static let generic = CameraModelSpec(
        modelFamily: "Fujifilm X/GFX",
        matchPrefixes: [],
        minimumXAppFirmware: nil,
        supportsNativeBLEBackup: false,
        hasDedicatedShutterDial: true,
        hasDedicatedExposureCompDial: true,
        hasDedicatedISODial: false,
        hasAutoModeSwitch: false,
        notes: [
            "Untested model. Read/write support is detected dynamically from live PTP descriptors."
        ]
    )

    public static func spec(for modelName: String) -> CameraModelSpec {
        let normalized = modelName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        for spec in knownModels {
            if spec.matchPrefixes.contains(where: { normalized.contains($0.uppercased()) }) {
                return spec
            }
        }
        return generic
    }
}

public struct PropertyCapability: Identifiable, Equatable, Sendable {
    public var id: UInt16 { code }
    public let code: UInt16
    public let name: String
    public let isSupported: Bool
    public let isWritable: Bool
    public let dialRestriction: DialRestriction?
    public let optionCount: Int

    public init(
        code: UInt16,
        name: String,
        isSupported: Bool,
        isWritable: Bool,
        dialRestriction: DialRestriction?,
        optionCount: Int
    ) {
        self.code = code
        self.name = name
        self.isSupported = isSupported
        self.isWritable = isWritable
        self.dialRestriction = dialRestriction
        self.optionCount = optionCount
    }
}

public struct CameraCapabilityProfile: Equatable, Sendable {
    public let device: DeviceInfo
    public let modelSpec: CameraModelSpec
    public let properties: [UInt16: PropertyCapability]
    public let hasBLEBackupCharacteristics: Bool

    public static let corePropertyCodes: [UInt16] = [
        PTPPropertyCode.exposureIndex.rawValue,
        PTPPropertyCode.exposureTime.rawValue,
        PTPPropertyCode.fNumber.rawValue,
        PTPPropertyCode.exposureBiasCompensation.rawValue,
        PTPPropertyCode.whiteBalance.rawValue,
        FujiPropertyCode.filmSimulation.rawValue,
        PTPPropertyCode.exposureProgramMode.rawValue,
        PTPPropertyCode.exposureMeteringMode.rawValue,
        PTPPropertyCode.focusMode.rawValue,
        FujiPropertyCode.autoISOSlot.rawValue,
        FujiPropertyCode.autoISO1Base.rawValue,
        FujiPropertyCode.autoISO1Max.rawValue,
        FujiPropertyCode.autoISO1MinShutter.rawValue,
        FujiPropertyCode.autoISO2Base.rawValue,
        FujiPropertyCode.autoISO2Max.rawValue,
        FujiPropertyCode.autoISO2MinShutter.rawValue,
        FujiPropertyCode.autoISO3Base.rawValue,
        FujiPropertyCode.autoISO3Max.rawValue,
        FujiPropertyCode.autoISO3MinShutter.rawValue
    ]

    public init(
        device: DeviceInfo,
        descriptions: [UInt16: DevicePropertyDescription],
        hasBLEBackupCharacteristics: Bool = false
    ) {
        self.device = device
        let spec = ModelCompatibilityDatabase.spec(for: device.model)
        self.modelSpec = spec
        self.hasBLEBackupCharacteristics = hasBLEBackupCharacteristics
        var mapped: [UInt16: PropertyCapability] = [:]
        let allCodes = Set(Self.corePropertyCodes).union(descriptions.keys)
        for code in allCodes {
            if let desc = descriptions[code] {
                let restriction = desc.isWritable ? nil : spec.dialRestriction(for: code)
                mapped[code] = PropertyCapability(
                    code: code,
                    name: ExposureValueFormatter.propertyName(for: code),
                    isSupported: true,
                    isWritable: desc.isWritable,
                    dialRestriction: restriction,
                    optionCount: desc.allowedValues.count
                )
            } else {
                mapped[code] = PropertyCapability(
                    code: code,
                    name: ExposureValueFormatter.propertyName(for: code),
                    isSupported: false,
                    isWritable: false,
                    dialRestriction: nil,
                    optionCount: 0
                )
            }
        }
        self.properties = mapped
    }

    public func capability(for code: UInt16) -> PropertyCapability {
        properties[code] ?? PropertyCapability(
            code: code,
            name: ExposureValueFormatter.propertyName(for: code),
            isSupported: false,
            isWritable: false,
            dialRestriction: nil,
            optionCount: 0
        )
    }

    public func dialGuidance(for code: UInt16) -> String? {
        capability(for: code).dialRestriction?.guidance
    }

    public var supportsRemoteSettings: Bool {
        properties.values.contains { $0.isSupported }
    }

    public var supportsAutoISOSelection: Bool {
        capability(for: FujiPropertyCode.autoISOSlot.rawValue).isSupported
    }

    public var supportsAutoISOBankEditing: Bool {
        capability(for: FujiPropertyCode.autoISO1Max.rawValue).isSupported
            || capability(for: FujiPropertyCode.autoISO2Max.rawValue).isSupported
            || capability(for: FujiPropertyCode.autoISO3Max.rawValue).isSupported
    }

    public var supportsNativeBLEBackup: Bool {
        hasBLEBackupCharacteristics || modelSpec.supportsNativeBLEBackup
    }

    public var readOnlyRestrictions: [DialRestriction] {
        properties.values
            .compactMap(\.dialRestriction)
            .sorted { $0.propertyCode < $1.propertyCode }
    }
}
