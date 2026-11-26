import Foundation
import Darwin
import XCTest
import VerifiedUSB
@testable import VerifiedSession

final class LocalSessionBoundaryTests: XCTestCase {
    private func temporaryRoot() throws -> URL {
        let root=FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("quad-lock-"+UUID().uuidString)
        try NativeFiles.ensurePrivateDirectory(root);return root
    }
    func testSessionLockRejectsSymlinkHardlinkAndFIFOWithoutChangingTarget() throws {
        let root=try temporaryRoot();defer { try? FileManager.default.removeItem(at:root) }
        let control=root.appendingPathComponent("control"),target=root.appendingPathComponent("target")
        try NativeFiles.ensurePrivateDirectory(control);try NativeFiles.writeData(Data("unchanged".utf8),to:target)
        let lock=control.appendingPathComponent("owner.lock")
        try FileManager.default.createSymbolicLink(at:lock,withDestinationURL:target)
        XCTAssertThrowsError(try SessionLock(control));XCTAssertEqual(try NativeFiles.readData(target),Data("unchanged".utf8))
        try FileManager.default.removeItem(at:lock)
        XCTAssertEqual(Darwin.link(target.path,lock.path),0)
        XCTAssertThrowsError(try SessionLock(control))
        try FileManager.default.removeItem(at:lock)
        XCTAssertEqual(mkfifo(lock.path,0o600),0)
        XCTAssertThrowsError(try SessionLock(control))
        try FileManager.default.removeItem(at:lock)
        let owner=try SessionLock(control)
        try withExtendedLifetime(owner) {
            XCTAssertThrowsError(try SessionLock(control))
            var info=stat();XCTAssertEqual(lstat(lock.path,&info),0);XCTAssertEqual(info.st_mode & 0o777,0o600)
        }
    }
    func testSessionLockRejectsSymlinkedControlDirectory() throws {
        let root=try temporaryRoot();defer { try? FileManager.default.removeItem(at:root) }
        let real=root.appendingPathComponent("real"),link=root.appendingPathComponent("control")
        try NativeFiles.ensurePrivateDirectory(real);try FileManager.default.createSymbolicLink(at:link,withDestinationURL:real)
        XCTAssertThrowsError(try SessionLock(link))
        XCTAssertFalse(FileManager.default.fileExists(atPath:real.appendingPathComponent("owner.lock").path))
    }
    func testSessionDefaultDoesNotSharePublishedState() throws {
        let config=try SessionOptions([],executable:URL(fileURLWithPath:"/Applications/Local.app/Contents/Helpers/VerifiedSession"))
        XCTAssertTrue(config.control.path.hasSuffix("Library/Application Support/Quad Monitor Local/control"))
        XCTAssertTrue(config.runs.path.hasSuffix("Quad Monitor Local/runs"))
    }
}
