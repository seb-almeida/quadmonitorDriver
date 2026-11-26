import XCTest
@testable import VerifiedDisplayCore

final class CapturePolicyTests: XCTestCase {
    private func permits(requested: UInt32 = 42, display: UInt32 = 42,
                         vendor: UInt32 = 0x5155, product: UInt32 = 1,
                         serial: UInt32 = 0x51550101, builtin: Bool = false,
                         mirrored: Bool = false) -> Bool {
        CapturePolicy.permits(requestedDisplayID: requested, displayID: display,
            vendorID: vendor, productID: product, serialNumber: serial,
            isBuiltin: builtin, isMirrored: mirrored)
    }
    func testOnlyExactIndependentQuadVirtualDisplayIsAllowed() {
        for serial: UInt32 in 0x51550101...0x51550103 { XCTAssertTrue(permits(serial: serial)) }
        XCTAssertFalse(permits(requested: 0, display: 0))
        XCTAssertFalse(permits(requested: 43))
        XCTAssertFalse(permits(vendor: 0x34c7))
        XCTAssertFalse(permits(product: 2))
        for serial: UInt32 in [0, 0x51550100, 0x51550104, UInt32.max] {
            XCTAssertFalse(permits(serial: serial))
        }
        XCTAssertFalse(permits(builtin: true))
        XCTAssertFalse(permits(mirrored: true))
        XCTAssertFalse(permits(builtin: true, mirrored: true))
    }
    func testOwnerMustBeCurrentNonInitParent() {
        XCTAssertTrue(CapturePolicy.validOwner(ownerPID: 123, parentPID: 123))
        for (owner, parent): (Int32, Int32) in [(123, 124), (123, 1), (1, 1), (0, 0), (-1, -1)] {
            XCTAssertFalse(CapturePolicy.validOwner(ownerPID: owner, parentPID: parent))
        }
    }
    func testPixelCopyRequiresCompleteNonOverflowingRowSpan() {
        XCTAssertEqual(CapturePolicy.pixelByteCount(stride: 7680, height: 1200, rowBytes: 7680, dataSize: 9216000), 9216000)
        XCTAssertEqual(CapturePolicy.pixelByteCount(stride: 7808, height: 2, rowBytes: 7680, dataSize: 15616), 15616)
        for (stride, height, rowBytes, size) in [
            (7679, 1200, 7680, 9216000), (7680, 1200, 7680, 9215999),
            (Int.max, 2, 1, Int.max), (-1, 1, 1, 1), (1, 0, 1, 1),
            (1, -1, 1, 1), (1, 1, 0, 1), (1, 1, 1, -1), (1, 1, 1, 0)
        ] {
            XCTAssertNil(CapturePolicy.pixelByteCount(stride: stride, height: height, rowBytes: rowBytes, dataSize: size))
        }
    }
}
