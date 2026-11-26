/// Pure, fail-closed policy for the native session's independent Quad desktops.
/// Metadata is identification, not proof of cryptographic display ownership.
public enum CapturePolicy {
    public static func validOwner(ownerPID: Int32, parentPID: Int32) -> Bool {
        ownerPID > 1 && ownerPID == parentPID
    }

    public static func permits(requestedDisplayID: UInt32, displayID: UInt32,
                               vendorID: UInt32, productID: UInt32, serialNumber: UInt32,
                               isBuiltin: Bool, isMirrored: Bool) -> Bool {
        requestedDisplayID != 0 && requestedDisplayID == displayID &&
        vendorID == 0x5155 && productID == 1 &&
        (0x51550101...0x51550103).contains(serialNumber) && !isBuiltin && !isMirrored
    }

    /// Validate the full row span before a raw CVPixelBuffer copy.
    public static func pixelByteCount(stride: Int, height: Int, rowBytes: Int, dataSize: Int) -> Int? {
        guard height > 0, rowBytes > 0, stride >= rowBytes, dataSize >= 0 else { return nil }
        let (required, overflow) = stride.multipliedReportingOverflow(by: height)
        guard !overflow, required > 0, required <= dataSize else { return nil }
        return required
    }
}
