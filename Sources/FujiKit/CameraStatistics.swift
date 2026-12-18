import Foundation

public struct CameraShotMetadata: Equatable, Codable, Sendable {
    public let shutterCount: Int?
    public let lensModel: String?
    public let iso: Int?

    public init(shutterCount: Int? = nil, lensModel: String? = nil, iso: Int? = nil) {
        self.shutterCount = shutterCount
        self.lensModel = lensModel
        self.iso = iso
    }
}

public struct CameraStatistics: Equatable, Codable, Sendable {
    public var cameraModel: String
    public var serialNumber: String
    public var firmwareVersion: String
    public var lensName: String?
    public var lastConnectedAt: Date?
    public var lastBatteryLevel: UInt8?
    public var lastStorageFreeBytes: UInt64?
    public var lastStorageCapacityBytes: UInt64?
    public var lastCardPhotoCount: Int
    public var lastCardJPEGCount: Int
    public var lastCardRAWCount: Int
    public var shutterCount: Int?
    public var totalPhotosImported: Int
    public var totalBytesImported: UInt64
    public var sessionCount: Int
    public var filmSimulationCounts: [String: Int]

    public init(
        cameraModel: String,
        serialNumber: String = "",
        firmwareVersion: String = "",
        lensName: String? = nil,
        lastConnectedAt: Date? = nil,
        lastBatteryLevel: UInt8? = nil,
        lastStorageFreeBytes: UInt64? = nil,
        lastStorageCapacityBytes: UInt64? = nil,
        lastCardPhotoCount: Int = 0,
        lastCardJPEGCount: Int = 0,
        lastCardRAWCount: Int = 0,
        shutterCount: Int? = nil,
        totalPhotosImported: Int = 0,
        totalBytesImported: UInt64 = 0,
        sessionCount: Int = 0,
        filmSimulationCounts: [String: Int] = [:]
    ) {
        self.cameraModel = cameraModel
        self.serialNumber = serialNumber
        self.firmwareVersion = firmwareVersion
        self.lensName = lensName
        self.lastConnectedAt = lastConnectedAt
        self.lastBatteryLevel = lastBatteryLevel
        self.lastStorageFreeBytes = lastStorageFreeBytes
        self.lastStorageCapacityBytes = lastStorageCapacityBytes
        self.lastCardPhotoCount = lastCardPhotoCount
        self.lastCardJPEGCount = lastCardJPEGCount
        self.lastCardRAWCount = lastCardRAWCount
        self.shutterCount = shutterCount
        self.totalPhotosImported = totalPhotosImported
        self.totalBytesImported = totalBytesImported
        self.sessionCount = sessionCount
        self.filmSimulationCounts = filmSimulationCounts
    }

    public var storageUsedFraction: Double? {
        guard let free = lastStorageFreeBytes,
              let capacity = lastStorageCapacityBytes,
              capacity > 0
        else { return nil }
        let used = capacity >= free ? capacity - free : 0
        return min(1.0, max(0.0, Double(used) / Double(capacity)))
    }

    public var topFilmSimulation: String? {
        filmSimulationCounts.max(by: { $0.value < $1.value })?.key
    }

    public mutating func recordShot(_ metadata: CameraShotMetadata) {
        if let count = metadata.shutterCount {
            shutterCount = max(shutterCount ?? 0, count)
        }
        if let lens = metadata.lensModel, !lens.isEmpty {
            lensName = lens
        }
    }

    public mutating func recordImport(byteCount: UInt64, metadata: CameraShotMetadata? = nil) {
        totalPhotosImported += 1
        totalBytesImported += byteCount
        if let metadata {
            recordShot(metadata)
        }
    }
}

public enum FujiEXIFParser {
    public static func parse(jpegData: Data) -> CameraShotMetadata? {
        guard jpegData.count > 12, jpegData[0] == 0xFF, jpegData[1] == 0xD8 else { return nil }
        var offset = 2
        while offset + 4 <= jpegData.count {
            guard jpegData[offset] == 0xFF else { break }
            let marker = jpegData[offset + 1]
            if marker == 0xDA || marker == 0xD9 { break }
            let length = Int(jpegData[offset + 2]) << 8 | Int(jpegData[offset + 3])
            guard length >= 2, offset + 2 + length <= jpegData.count else { break }
            if marker == 0xE1 {
                let payloadStart = offset + 4
                let payloadEnd = offset + 2 + length
                if payloadEnd - payloadStart > 6 {
                    let header = jpegData[payloadStart..<(payloadStart + 6)]
                    if header == Data([0x45, 0x78, 0x69, 0x66, 0x00, 0x00]) {
                        let tiff = Data(jpegData[(payloadStart + 6)..<payloadEnd])
                        return parseTIFF(tiff)
                    }
                }
            }
            offset += 2 + length
        }
        return nil
    }

    private static func parseTIFF(_ data: Data) -> CameraShotMetadata? {
        guard data.count >= 8 else { return nil }
        let littleEndian: Bool
        if data[0] == 0x49 && data[1] == 0x49 {
            littleEndian = true
        } else if data[0] == 0x4D && data[1] == 0x4D {
            littleEndian = false
        } else {
            return nil
        }
        func u16(_ at: Int) -> UInt16? {
            guard at >= 0, at + 2 <= data.count else { return nil }
            let b0 = UInt16(data[at])
            let b1 = UInt16(data[at + 1])
            return littleEndian ? (b0 | (b1 << 8)) : ((b0 << 8) | b1)
        }
        func u32(_ at: Int) -> UInt32? {
            guard at >= 0, at + 4 <= data.count else { return nil }
            let b0 = UInt32(data[at])
            let b1 = UInt32(data[at + 1])
            let b2 = UInt32(data[at + 2])
            let b3 = UInt32(data[at + 3])
            return littleEndian
                ? (b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
                : ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
        }
        guard let ifd0Offset = u32(4).map(Int.init), let ifd0Count = u16(ifd0Offset) else { return nil }
        var exifOffset: Int?
        for index in 0..<Int(ifd0Count) {
            let entry = ifd0Offset + 2 + index * 12
            guard let tag = u16(entry) else { break }
            if tag == 0x8769, let value = u32(entry + 8) {
                exifOffset = Int(value)
            }
        }
        guard let exifOffset, let exifCount = u16(exifOffset) else { return nil }
        var shutterCount: Int?
        var lensModel: String?
        var iso: Int?

        for index in 0..<Int(exifCount) {
            let entry = exifOffset + 2 + index * 12
            guard let tag = u16(entry), let type = u16(entry + 2), let count = u32(entry + 4) else { break }
            if tag == 0x8827, type == 3, count >= 1 {
                iso = u16(entry + 8).map(Int.init)
            } else if tag == 0xA434, type == 2, count > 1 {
                let strOffset = count <= 4 ? (entry + 8) : Int(u32(entry + 8) ?? 0)
                if strOffset >= 0, strOffset + Int(count) <= data.count {
                    let bytes = data[strOffset..<(strOffset + Int(count))]
                    let text = String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { lensModel = text }
                }
            } else if tag == 0x927C, count >= 14, let makerOffset = u32(entry + 8).map(Int.init) {
                if makerOffset + Int(count) <= data.count {
                    let makerData = Data(data[makerOffset..<(makerOffset + Int(count))])
                    if let parsedCount = parseFujiMakerNote(makerData) {
                        shutterCount = parsedCount
                    }
                }
            }
        }

        if shutterCount == nil && lensModel == nil && iso == nil { return nil }
        return CameraShotMetadata(shutterCount: shutterCount, lensModel: lensModel, iso: iso)
    }

    private static func parseFujiMakerNote(_ data: Data) -> Int? {
        let prefix = Data("FUJIFILM".utf8)
        guard data.count >= 14, data.prefix(8) == prefix else { return nil }
        func u16(_ at: Int) -> UInt16? {
            guard at >= 0, at + 2 <= data.count else { return nil }
            return UInt16(data[at]) | (UInt16(data[at + 1]) << 8)
        }
        func u32(_ at: Int) -> UInt32? {
            guard at >= 0, at + 4 <= data.count else { return nil }
            return UInt32(data[at])
                | (UInt32(data[at + 1]) << 8)
                | (UInt32(data[at + 2]) << 16)
                | (UInt32(data[at + 3]) << 24)
        }
        guard let ifdStart = u32(8).map(Int.init), let count = u16(ifdStart) else { return nil }
        for index in 0..<Int(count) {
            let entry = ifdStart + 2 + index * 12
            guard let tag = u16(entry), let type = u16(entry + 2) else { break }
            if tag == 0x1438 {
                if type == 3, let val = u16(entry + 8) {
                    return Int(val)
                }
                if type == 4, let val = u32(entry + 8) {
                    return Int(val)
                }
            }
        }
        return nil
    }
}
