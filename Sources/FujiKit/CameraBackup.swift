import Foundation

public enum CameraBackupKind: String, Codable, Equatable, Sendable {
    case logicalSnapshot
    case nativeBLE

    public var displayName: String {
        switch self {
        case .logicalSnapshot: return "Settings Snapshot"
        case .nativeBLE: return "Full BLE Backup"
        }
    }
}

public struct CameraBackupMetadata: Equatable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public let createdAt: Date
    public let cameraModel: String
    public let serialNumber: String
    public let firmwareVersion: String
    public var notes: String
    public let kind: CameraBackupKind

    public init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = Date(),
        cameraModel: String,
        serialNumber: String = "",
        firmwareVersion: String = "",
        notes: String = "",
        kind: CameraBackupKind
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.cameraModel = cameraModel
        self.serialNumber = serialNumber
        self.firmwareVersion = firmwareVersion
        self.notes = notes
        self.kind = kind
    }
}

public struct CameraBackupDiffItem: Identifiable, Equatable, Sendable {
    public var id: UInt16 { code }
    public let code: UInt16
    public let name: String
    public let currentValue: PTPPropertyValue?
    public let backupValue: PTPPropertyValue
    public let isWritable: Bool
    public let skipReason: String?

    public var isChanged: Bool {
        currentValue != backupValue
    }
}

public struct CameraBackup: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID { metadata.id }
    public var metadata: CameraBackupMetadata
    public var properties: [UInt16: PTPPropertyValue]
    public var autoISO: AutoISOState?
    public var rawPayload: Data?

    public init(
        metadata: CameraBackupMetadata,
        properties: [UInt16: PTPPropertyValue] = [:],
        autoISO: AutoISOState? = nil,
        rawPayload: Data? = nil
    ) {
        self.metadata = metadata
        self.properties = properties
        self.autoISO = autoISO
        self.rawPayload = rawPayload
    }

    public static func snapshot(
        name: String,
        notes: String = "",
        device: DeviceInfo,
        descriptions: [UInt16: DevicePropertyDescription],
        createdAt: Date = Date()
    ) -> CameraBackup {
        var values: [UInt16: PTPPropertyValue] = [:]
        for (code, desc) in descriptions {
            values[code] = desc.currentValue
        }
        let metadata = CameraBackupMetadata(
            name: name,
            createdAt: createdAt,
            cameraModel: device.model.isEmpty ? "Fujifilm Camera" : device.model,
            serialNumber: device.serialNumber,
            firmwareVersion: device.version,
            notes: notes,
            kind: .logicalSnapshot
        )
        return CameraBackup(
            metadata: metadata,
            properties: values,
            autoISO: AutoISOState.extract(from: descriptions),
            rawPayload: nil
        )
    }

    public static func nativeBLEBackup(
        name: String,
        notes: String = "",
        cameraModel: String,
        serialNumber: String = "",
        firmwareVersion: String = "",
        payload: Data,
        createdAt: Date = Date()
    ) -> CameraBackup {
        let metadata = CameraBackupMetadata(
            name: name,
            createdAt: createdAt,
            cameraModel: cameraModel,
            serialNumber: serialNumber,
            firmwareVersion: firmwareVersion,
            notes: notes,
            kind: .nativeBLE
        )
        return CameraBackup(metadata: metadata, properties: [:], autoISO: nil, rawPayload: payload)
    }

    public func isModelCompatible(with deviceModel: String) -> Bool {
        let a = metadata.cameraModel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let b = deviceModel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return a.isEmpty || b.isEmpty || a == b
    }

    public func diff(
        against descriptions: [UInt16: DevicePropertyDescription],
        capability: CameraCapabilityProfile? = nil
    ) -> [CameraBackupDiffItem] {
        properties.keys.sorted().compactMap { code in
            guard let target = properties[code] else { return nil }
            let name = ExposureValueFormatter.propertyName(for: code)
            guard let desc = descriptions[code] else {
                return CameraBackupDiffItem(
                    code: code,
                    name: name,
                    currentValue: nil,
                    backupValue: target,
                    isWritable: false,
                    skipReason: "Unsupported by camera"
                )
            }
            let skipReason: String?
            if !desc.isWritable {
                skipReason = capability?.dialGuidance(for: code) ?? "Read-only or dial locked"
            } else if !desc.accepts(target) {
                skipReason = "Value outside camera range"
            } else {
                skipReason = nil
            }
            return CameraBackupDiffItem(
                code: code,
                name: name,
                currentValue: desc.currentValue,
                backupValue: target,
                isWritable: desc.isWritable && skipReason == nil,
                skipReason: skipReason
            )
        }
    }

    public func restorePlan(
        against descriptions: [UInt16: DevicePropertyDescription],
        capability: CameraCapabilityProfile? = nil
    ) -> PresetApplyPlan {
        var writes: [(code: UInt16, value: PTPPropertyValue)] = []
        var unchanged: [UInt16] = []
        var skipped: [PresetSkipReason] = []
        for item in diff(against: descriptions, capability: capability) {
            if !item.isChanged {
                unchanged.append(item.code)
            } else if item.isWritable {
                writes.append((code: item.code, value: item.backupValue))
            } else {
                skipped.append(
                    PresetSkipReason(
                        code: item.code,
                        name: item.name,
                        reason: item.skipReason ?? "Read-only"
                    )
                )
            }
        }
        return PresetApplyPlan(writes: writes, unchanged: unchanged, skipped: skipped)
    }
}
