import XCTest
import Foundation
import Darwin
@testable import VerifiedUSB

/// Offline tests only: no capture, device enumeration, USB, or permission APIs.
final class NativeFilesTests: XCTestCase {
    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let root=FileManager.default.temporaryDirectory
        let directory=root.appendingPathComponent("quad-private-tests-"+UUID().uuidString)
        try NativeFiles.ensurePrivateDirectory(directory)
        defer { try? FileManager.default.removeItem(at:directory) }
        try body(directory)
    }
    private func mode(_ path: URL) throws -> mode_t {
        var info=stat()
        guard lstat(path.path,&info)==0 else { throw NativeFiles.Failure.io(errno) }
        return info.st_mode & 0o7777
    }
    func testPrivateModesAtomicReplacementAndBoundedReads() throws {
        try withDirectory { directory in
            XCTAssertEqual(try mode(directory),0o700)
            let file=directory.appendingPathComponent("state.json")
            try NativeFiles.write(["state":"old"],to:file)
            XCTAssertEqual(try mode(file),0o600)
            try NativeFiles.write(["state":"new"],to:file)
            XCTAssertEqual(NativeFiles.read(file)?["state"] as? String,"new")
            XCTAssertEqual(try mode(file),0o600)
            XCTAssertThrowsError(try NativeFiles.readData(file,maxBytes:1))
            XCTAssertThrowsError(try NativeFiles.readData(file,maxBytes:-1))
            let large=directory.appendingPathComponent("large.json")
            try NativeFiles.write(["value":String(repeating:"x",count:1_048_577)],to:large)
            XCTAssertThrowsError(try NativeFiles.readData(large))
            XCTAssertNil(NativeFiles.read(large))
            try NativeFiles.touch(file)
            XCTAssertEqual(try NativeFiles.readData(file,maxBytes:0),Data())
        }
    }
    func testSymlinkReadWriteAndLogAreRejectedWithoutTargetChanges() throws {
        try withDirectory { directory in
            let target=directory.appendingPathComponent("target")
            let link=directory.appendingPathComponent("link")
            let original=Data("unchanged".utf8)
            try NativeFiles.writeData(original,to:target)
            try FileManager.default.createSymbolicLink(at:link,withDestinationURL:target)
            XCTAssertThrowsError(try NativeFiles.readData(link))
            XCTAssertThrowsError(try NativeFiles.writeData(Data("overwrite".utf8),to:link))
            XCTAssertThrowsError(try NativeFiles.touch(link))
            XCTAssertThrowsError(try NativeFiles.privateLog(link))
            XCTAssertEqual(try NativeFiles.readData(target),original)
        }
    }
    func testHardlinksAndNonregularFilesAreRejected() throws {
        try withDirectory { directory in
            let first=directory.appendingPathComponent("first")
            let second=directory.appendingPathComponent("second")
            try NativeFiles.writeData(Data([1,2,3]),to:first)
            XCTAssertEqual(Darwin.link(first.path,second.path),0)
            XCTAssertThrowsError(try NativeFiles.readData(first))
            XCTAssertThrowsError(try NativeFiles.writeData(Data(),to:first))
            XCTAssertThrowsError(try NativeFiles.privateLog(second))
            XCTAssertThrowsError(try NativeFiles.readData(directory))
            let fifo=directory.appendingPathComponent("fifo")
            XCTAssertEqual(mkfifo(fifo.path,0o600),0)
            XCTAssertThrowsError(try NativeFiles.readData(fifo))
            XCTAssertThrowsError(try NativeFiles.privateLog(fifo))
        }
    }
    func testOnlyExplicitLeafDirectoryIsRepaired() throws {
        try withDirectory { directory in
            let child=directory.appendingPathComponent("child")
            try FileManager.default.createDirectory(at:child,withIntermediateDirectories:false,
                attributes:[.posixPermissions:0o755])
            XCTAssertEqual(chmod(child.path,0o755),0)
            XCTAssertThrowsError(try NativeFiles.writeData(Data(),to:child.appendingPathComponent("state")))
            XCTAssertEqual(try mode(child),0o755)
            try NativeFiles.ensurePrivateDirectory(child)
            XCTAssertEqual(try mode(child),0o700)
            let alias=directory.appendingPathComponent("alias")
            try FileManager.default.createSymbolicLink(at:alias,withDestinationURL:child)
            XCTAssertThrowsError(try NativeFiles.ensurePrivateDirectory(alias))
            XCTAssertThrowsError(try NativeFiles.writeData(Data(),to:alias.appendingPathComponent("state")))
        }
    }
    func testLogAppendModeAndDescriptorFlags() throws {
        try withDirectory { directory in
            let file=directory.appendingPathComponent("events")
            try NativeFiles.writeData(Data("one\n".utf8),to:file)
            XCTAssertEqual(chmod(file.path,0o644),0)
            let handle=try NativeFiles.privateLog(file)
            defer { try? handle.close() }
            XCTAssertNotEqual(fcntl(handle.fileDescriptor,F_GETFD)&FD_CLOEXEC,0)
            XCTAssertNotEqual(fcntl(handle.fileDescriptor,F_GETFL)&O_APPEND,0)
            try handle.write(contentsOf:Data("two\n".utf8))
            XCTAssertEqual(try mode(file),0o600)
            XCTAssertEqual(try NativeFiles.readData(file),Data("one\ntwo\n".utf8))
        }
    }
    func testRotationPrivateFilesAndUnsafeArchiveRejection() throws {
        try withDirectory { directory in
            let path=directory.appendingPathComponent("events.jsonl")
            let log=try NativeEventLog(path)
            let event=["payload":String(repeating:"x",count:900_000)]
            for _ in 0..<30 { try log.write(event) }
            for suffix in ["",".1",".2"] {
                let file=URL(fileURLWithPath:path.path+suffix)
                XCTAssertEqual(try mode(file),0o600)
                let size=try FileManager.default.attributesOfItem(atPath:file.path)[.size] as? NSNumber
                XCTAssertLessThanOrEqual(try XCTUnwrap(size).uint64Value,8*1024*1024)
            }
            XCTAssertThrowsError(try log.write(["payload":String(repeating:"x",count:1_048_577)]))
            let unsafe=directory.appendingPathComponent("unsafe.jsonl")
            let target=directory.appendingPathComponent("target")
            try NativeFiles.writeData(Data("untouched".utf8),to:target)
            try FileManager.default.createSymbolicLink(at:URL(fileURLWithPath:unsafe.path+".1"),withDestinationURL:target)
            let unsafeLog=try NativeEventLog(unsafe)
            XCTAssertThrowsError(try { for _ in 0..<12 { try unsafeLog.write(event) } }())
            XCTAssertEqual(try NativeFiles.readData(target),Data("untouched".utf8))
        }
    }
    /// Static no-pixel-persistence contract without running capture or USB.
    func testNativeOutputHasNoFrameFileSink() throws {
        let source=URL(fileURLWithPath:#filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/VerifiedUSB/NativeFrameOutput.swift")
        let text=try String(contentsOf:source,encoding:.utf8)
        XCTAssertFalse(text.contains("first_frame.bin"))
        XCTAssertFalse(text.contains("data.write(to:"))
        XCTAssertFalse(text.contains("writeData(data"))
    }
}
