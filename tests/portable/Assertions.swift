// Portable assertion support for running the repository's simple test methods
// when Apple's XCTest framework is absent. This is NOT XCTest and does not
// claim XCTest discovery/lifecycle/reporting compatibility. The runner rejects
// unsupported lifecycle/async features and records skipped cases separately.
import Foundation

class AuditTestCase {}
struct AuditSkip: Error { let reason: String; init(_ reason: String) { self.reason = reason } }
struct AuditUnwrapFailure: Error {}
final class AuditResults: @unchecked Sendable {
    private let lock = NSLock()
    private var failures = 0
    private var assertions = 0
    func check(_ condition: Bool, _ message: String, file: StaticString, line: UInt) {
        lock.lock(); defer { lock.unlock() }
        assertions += 1
        if !condition { failures += 1; print("ASSERTION FAILED \(file):\(line): \(message)") }
    }
    var counts: (failures: Int, assertions: Int) {
        lock.lock(); defer { lock.unlock() }; return (failures, assertions)
    }
}
let auditResults = AuditResults()

func AuditAssertTrue(_ value: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { auditResults.check(try value(), message(), file:file,line:line) }
    catch { auditResults.check(false,"Unexpected error: \(error)",file:file,line:line) }
}
func AuditAssertFalse(_ value: @autoclosure () throws -> Bool, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { auditResults.check(try !value(), message(), file:file,line:line) }
    catch { auditResults.check(false,"Unexpected error: \(error)",file:file,line:line) }
}
func AuditAssertEqual<T: Equatable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { let a=try lhs(),b=try rhs();auditResults.check(a==b,"\(a) != \(b) \(message())",file:file,line:line) }
    catch { auditResults.check(false,"Unexpected error: \(error)",file:file,line:line) }
}
func AuditAssertEqual<T: BinaryFloatingPoint>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T, accuracy: T, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { let a=try lhs(),b=try rhs();auditResults.check(a==b || abs(a-b)<=accuracy,"\(a) != \(b), accuracy \(accuracy) \(message())",file:file,line:line) }
    catch { auditResults.check(false,"Unexpected error: \(error)",file:file,line:line) }
}
func AuditAssertNotEqual<T: Equatable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { let a=try lhs(),b=try rhs();auditResults.check(a != b,"\(a) == \(b) \(message())",file:file,line:line) }
    catch { auditResults.check(false,"Unexpected error: \(error)",file:file,line:line) }
}
func AuditAssertNil<T>(_ value: @autoclosure () throws -> T?, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { auditResults.check(try value()==nil,message(),file:file,line:line) }
    catch { auditResults.check(false,"Unexpected error: \(error)",file:file,line:line) }
}
func AuditAssertNotNil<T>(_ value: @autoclosure () throws -> T?, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { auditResults.check(try value() != nil,message(),file:file,line:line) }
    catch { auditResults.check(false,"Unexpected error: \(error)",file:file,line:line) }
}
func AuditUnwrap<T>(_ value: @autoclosure () throws -> T?, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) throws -> T {
    guard let result = try value() else {
        auditResults.check(false,"Unexpected nil \(message())",file:file,line:line); throw AuditUnwrapFailure()
    }
    auditResults.check(true,"",file:file,line:line);return result
}
func AuditAssertThrowsError<T>(_ value: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line, _ handler: (Error) -> Void = { _ in }) {
    do { _ = try value();auditResults.check(false,"Expected error \(message())",file:file,line:line) }
    catch { auditResults.check(true,"",file:file,line:line);handler(error) }
}
func AuditFail(_ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    auditResults.check(false,message,file:file,line:line)
}
func AuditAssertLessThan<T: Comparable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { let a=try lhs(),b=try rhs();auditResults.check(a<b,message(),file:file,line:line) }
    catch { auditResults.check(false,"Unexpected error: \(error)",file:file,line:line) }
}
func AuditAssertLessThanOrEqual<T: Comparable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { let a=try lhs(),b=try rhs();auditResults.check(a<=b,message(),file:file,line:line) }
    catch { auditResults.check(false,"Unexpected error: \(error)",file:file,line:line) }
}
func AuditAssertGreaterThan<T: Comparable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { let a=try lhs(),b=try rhs();auditResults.check(a>b,message(),file:file,line:line) }
    catch { auditResults.check(false,"Unexpected error: \(error)",file:file,line:line) }
}
func AuditAssertGreaterThanOrEqual<T: Comparable>(_ lhs: @autoclosure () throws -> T, _ rhs: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    do { let a=try lhs(),b=try rhs();auditResults.check(a>=b,message(),file:file,line:line) }
    catch { auditResults.check(false,"Unexpected error: \(error)",file:file,line:line) }
}
