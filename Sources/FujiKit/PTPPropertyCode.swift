public enum PTPPropertyCode: UInt16, CaseIterable, Sendable {
    case batteryLevel = 0x5001
    case whiteBalance = 0x5005
    case fNumber = 0x5007
    case focusMode = 0x500a
    case exposureMeteringMode = 0x500b
    case exposureTime = 0x500d
    case exposureProgramMode = 0x500e
    case exposureIndex = 0x500f
    case exposureBiasCompensation = 0x5010
    case stillCaptureMode = 0x5013
}
