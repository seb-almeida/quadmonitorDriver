import Foundation
import XCTest
import Darwin
@testable import QuadMonitor
import VerifiedUSB

final class LocalBoundaryTests: XCTestCase {
    private func temporaryRoot() throws -> URL {
        let temporary=FileManager.default.temporaryDirectory.path
        let canonical=try XCTUnwrap(realpath(temporary,nil));defer { free(canonical) }
        let parent=URL(fileURLWithPath:String(cString:canonical))
        let root=parent.appendingPathComponent("quad-boundary-"+UUID().uuidString)
        try NativeFiles.ensurePrivateDirectory(root)
        return root
    }
    func testLockedPackagedDefaultsRejectPathOverrides() throws {
        let defaults=DesktopAppConfiguration.bundledDefaults(bundle:URL(fileURLWithPath:"/Applications/Local.app"),support:URL(fileURLWithPath:"/nonexistent/test-support"))
        XCTAssertEqual(defaults["privacy_build"],"true")
        XCTAssertTrue(try DesktopAppConfiguration.parse(["app"],defaults:defaults).dataRoot.path.hasSuffix("Quad Monitor Local"))
        for key in ["resources","coordinator","data-root"] {
            XCTAssertThrowsError(try DesktopAppConfiguration.parse(["app","--\(key)=/tmp/override"],defaults:defaults))
        }
        let config=try DesktopAppConfiguration.parse(["app","--fps=30","--demo"],defaults:defaults)
        XCTAssertEqual(config.fps,30);XCTAssertTrue(config.demo);XCTAssertFalse(config.pinDock)
        var development=defaults;development.removeValue(forKey:"privacy_build")
        XCTAssertEqual(try DesktopAppConfiguration.parse(["app","--data-root=/tmp/explicit-dev"],defaults:development).dataRoot.path,"/tmp/explicit-dev")
    }
    func testLogsAcceptOnlyOwnedRealImmediateChildren() throws {
        let root=try temporaryRoot();defer { try? FileManager.default.removeItem(at:root) }
        let runs=root.appendingPathComponent("runs"),run=runs.appendingPathComponent("native_test")
        try NativeFiles.ensurePrivateDirectory(runs);try NativeFiles.ensurePrivateDirectory(run)
        XCTAssertEqual(DesktopAppConfiguration.validatedLogsDirectory(run.path,in:runs)?.path,run.path)
        let nested=run.appendingPathComponent("nested");try NativeFiles.ensurePrivateDirectory(nested)
        for path in [root.path,runs.path,nested.path,root.appendingPathComponent("missing").path,"relative/path",runs.path+"/../runs/native_test",runs.path+"/./native_test",run.path+"\0suffix"] {
            XCTAssertNil(DesktopAppConfiguration.validatedLogsDirectory(path,in:runs),path)
        }
        let file=runs.appendingPathComponent("not-directory");try NativeFiles.writeData(Data(),to:file)
        XCTAssertNil(DesktopAppConfiguration.validatedLogsDirectory(file.path,in:runs))
        let link=runs.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:run)
        XCTAssertNil(DesktopAppConfiguration.validatedLogsDirectory(link.path,in:runs))
        let rootLink=root.appendingPathComponent("runs-link")
        try FileManager.default.createSymbolicLink(at:rootLink,withDestinationURL:runs)
        XCTAssertNil(DesktopAppConfiguration.validatedLogsDirectory(rootLink.appendingPathComponent("native_test").path,in:rootLink))
    }
    func testPreferencesArePrivateAndDockDefaultIsOptIn() throws {
        let root=try temporaryRoot();defer { try? FileManager.default.removeItem(at:root) }
        let defaults=DesktopAppConfiguration.bundledDefaults(bundle:URL(fileURLWithPath:"/Applications/Local.app"),support:root)
        var config=try DesktopAppConfiguration.parse(["app"],defaults:defaults)
        XCTAssertFalse(config.pinDock);try config.savePreferences()
        let preferences=config.controlDirectory.appendingPathComponent("preferences.json")
        var info=stat();XCTAssertEqual(lstat(preferences.path,&info),0);XCTAssertEqual(info.st_mode & 0o777,0o600)
        XCTAssertEqual(lstat(config.controlDirectory.path,&info),0);XCTAssertEqual(info.st_mode & 0o777,0o700)
        var row=try XCTUnwrap(JSONSerialization.jsonObject(with:NativeFiles.readData(preferences)) as? [String:Any])
        row.removeValue(forKey:"pinDock")
        try NativeFiles.write(row,to:preferences)
        XCTAssertFalse(try DesktopAppConfiguration.parse(["app"],defaults:defaults).pinDock)
        config.pinDock=true;try config.savePreferences()
        XCTAssertTrue(try DesktopAppConfiguration.parse(["app"],defaults:defaults).pinDock)
    }
}
