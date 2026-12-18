public enum FujiPropertyCode: UInt16, CaseIterable, Sendable {
    case filmSimulation = 0xd001
    case imageQuality = 0xd018
    case exposureIndex = 0xd02a

    case isoAutoSetting1 = 0xd115
    case isoAutoSetting2 = 0xd116
    case isoAutoSetting3 = 0xd117

    case autoISOSlot = 0xd170
    case autoISO1Base = 0xd171
    case autoISO1Max = 0xd172
    case autoISO1MinShutter = 0xd173
    case autoISO2Base = 0xd174
    case autoISO2Max = 0xd175
    case autoISO2MinShutter = 0xd176
    case autoISO3Base = 0xd177
    case autoISO3Max = 0xd178
    case autoISO3MinShutter = 0xd179

    case priorityMode = 0xd20b
    case dialLockState = 0xd20c
    case eventsList = 0xd212
    case shutterSpeed = 0xd219
    case compressSmall = 0xd226
    case enableCorrectFileSize = 0xd227
    case filterState = 0xd22b
    case shutterSpeed2 = 0xd240
    case storageID = 0xd244
    case filteredObjectCount = 0xd620
    case filteredObjectHandles = 0xd621

    case cameraState = 0xdf00
    case clientState = 0xdf01
    case imageGetVersion = 0xdf21
    case getObjectVersion = 0xdf22
    case autoSaveVersion = 0xdf23
    case remoteVersion = 0xdf24
    case remoteGetObjectVersion = 0xdf25
    case remotePhotoViewExVersion = 0xdf28
    case remoteExVersion = 0xdf2a
}
